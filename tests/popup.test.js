const { test } = require("node:test");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");

function popup(urls) {
  const tree = [{ children: urls.map((url, i) => ({ id: String(i), url })) }];
  const chrome = {
    bookmarks: { getTree: async () => tree },
    runtime: { getManifest: () => ({ version: "1.2.0" }) },
    history: {},
  };
  const context = vm.createContext({
    chrome, document: { getElementById: () => ({}) }, URL, URLSearchParams,
    crypto, TextEncoder, setTimeout, clearTimeout,
  });
  vm.runInContext(fs.readFileSync("extension/popup.js", "utf8").replace(/init\(\);\s*$/, ""), context);
  return context;
}

test("only relevant variants, distinct days, and at most six concurrent reads", async () => {
  const urls = Array.from({ length: 15 }, (_, i) => "https://a.test/" + i + "?b=1&a=2");
  const app = popup(urls);
  const now = Date.now();
  const variant = "https://A.TEST:443/0/?a=2&b=1#x";
  const calls = [];
  let active = 0, peak = 0;
  app.chrome.history.search = (_, done) => done([...urls, variant, variant, "https://private.test/"]
    .map(url => ({ url, lastVisitTime: now })));
  app.chrome.history.getVisits = ({ url }, done) => {
    calls.push(url);
    peak = Math.max(peak, ++active);
    setImmediate(() => {
      active--;
      done([now, now, now - 29 * 86400000].map(visitTime => ({ visitTime })));
    });
  };
  const data = await app.collectPayload();
  assert.equal(data.historyComplete, true);
  assert.deepEqual(calls.sort(), [...urls, variant].sort());
  assert.equal(peak, 6);
  assert.ok(data.history.every(item => item.activeDays.length === 1));
});

test("a saturated history search splits into smaller windows", async () => {
  const app = popup([]);
  let calls = 0;
  app.chrome.history.search = ({ maxResults }, done) => done(++calls === 1 ? Array(maxResults) : []);
  assert.equal((await app.collectPayload()).historyComplete, true);
  assert.equal(calls, 3);
});

test("search errors, visit errors and missing visits fail closed", async () => {
  const url = "https://a.test/";
  const app = popup([url]);
  const fail = () => { throw new Error("Unavailable"); };
  app.chrome.history.search = fail;
  assert.equal((await app.collectPayload()).historyComplete, false);
  const lastVisitTime = Date.now();
  app.chrome.history.search = (_, done) => done([{ url, lastVisitTime }]);
  for (const read of [fail, (_, done) => done([])]) {
    app.chrome.history.getVisits = read;
    const payload = await app.collectPayload();
    assert.equal(payload.historyComplete, false);
    assert.equal(payload.history.length, 0);
  }
});

test("copies insert at their final indices after existing nodes reorder", async () => {
  const app = popup([]);
  const ids = ["a", "b"];
  Object.assign(app.chrome.bookmarks, {
    getChildren: (_, done) => done(ids.map(id => ({ id }))),
    move: (id, { index }, done) => {
      ids.splice(ids.indexOf(id), 1);
      ids.splice(index, 0, id);
      done();
    },
    create: ({ index, title }, done) => { ids.splice(index, 0, title); done(); },
  });
  const result = await app.applyOps({
    deletes: [], moves: [], retitles: [],
    reorders: [{ folderId: "1", orderedChildIds: ["b", "a"] }],
    creates: [{ parentId: "1", index: 1, title: "c", url: "https://c.test/" }],
  });
  assert.equal(result.ok, true);
  assert.deepEqual(ids, ["b", "c", "a"]);
  assert.equal(result.counts.created, 1);
});

test("stale plan detection ignores visit metadata but notices a lost original", async () => {
  const app = popup(["https://a.test/"]);
  const tree = await app.chrome.bookmarks.getTree();
  const original = await app.treeDigest(tree);
  tree[0].children[0].dateLastUsed = Date.now();
  assert.equal(await app.treeDigest(tree), original);
  tree[0].children.pop();
  assert.notEqual(await app.treeDigest(tree), original);
});
