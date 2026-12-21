// Maruko Companion popup. All logic lives here (no service worker): the
// popup drives sending the tree, polling Maruko for the confirmed ops, and
// applying them via chrome.bookmarks. If the popup closes mid-flow, the
// session id persists in storage and reopening the popup resumes.

const HISTORY_WINDOW_MS = 30 * 24 * 60 * 60 * 1000;
const POLL_INTERVAL_MS = 1500;
const BOOKMARK_API_TIMEOUT_MS = 15000;

const els = {
  pairingSection: document.getElementById("pairing-section"),
  pairingInput: document.getElementById("pairing-input"),
  pairingSave: document.getElementById("pairing-save"),
  mainSection: document.getElementById("main-section"),
  send: document.getElementById("send"),
  hint: document.getElementById("hint"),
  status: document.getElementById("status"),
  keepOpen: document.getElementById("keep-open"),
  repair: document.getElementById("repair"),
};

let pairing = null; // { port, token }
let pollTimer = null;
let applying = false;

function failureResult(message) {
  return {
    ok: false,
    counts: { deleted: 0, retitled: 0, moved: 0 },
    errors: [{ op: "apply", id: null, message }],
  };
}

function chromeCall(label, fn, ...args) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      reject(new Error(`${label} did not finish after ${BOOKMARK_API_TIMEOUT_MS / 1000} seconds.`));
    }, BOOKMARK_API_TIMEOUT_MS);

    try {
      fn(...args, (result) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        const lastError = chrome.runtime.lastError;
        if (lastError) {
          reject(new Error(lastError.message));
        } else {
          resolve(result);
        }
      });
    } catch (error) {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(error);
    }
  });
}

function setStatus(text, kind) {
  els.status.textContent = text || "";
  els.status.className = "status" + (kind ? " " + kind : "");
}

function showPairing() {
  els.pairingSection.hidden = false;
  els.mainSection.hidden = true;
}

function showMain() {
  els.pairingSection.hidden = true;
  els.mainSection.hidden = false;
}

// --- Maruko API -------------------------------------------------------

function baseURL() {
  return `http://127.0.0.1:${pairing.port}`;
}

async function api(method, path, body) {
  const response = await fetch(baseURL() + path, {
    method,
    headers: {
      "X-Maruko-Token": pairing.token,
      ...(body ? { "Content-Type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(payload.error || `Maruko answered ${response.status}.`);
  }
  return payload;
}

async function ping() {
  const info = await api("GET", "/ping");
  return info.app === "maruko";
}

// --- Pairing ----------------------------------------------------------

async function savePairing() {
  const code = els.pairingInput.value.trim();
  const dash = code.indexOf("-");
  const port = Number(code.slice(0, dash));
  const token = code.slice(dash + 1);
  if (dash < 1 || !Number.isInteger(port) || port <= 0 || !token) {
    setStatus("That doesn't look like a Maruko pairing code.", "error");
    return;
  }

  pairing = { port, token };
  try {
    await ping();
  } catch (error) {
    pairing = null;
    setStatus(`Could not reach Maruko: ${error.message} Is the app open on the Chrome Extension screen?`, "error");
    return;
  }

  await chrome.storage.local.set({ pairing });
  setStatus("Connected to Maruko.", "ok");
  showMain();
}

// --- Send -------------------------------------------------------------

// Match URLNormalizer's host, default port, fragment, slash and query rules.
// Keep the raw variant for getVisits. Swift merges variants by calendar day.
function bookmarkKey(raw) {
  try {
    const url = new URL(raw);
    url.hash = "";
    if (url.pathname.length > 1 && url.pathname.endsWith("/")) {
      url.pathname = url.pathname.slice(0, -1);
    }
    const query = new URLSearchParams(url.search.slice(1).replaceAll("+", "%2B"));
    url.search = "";
    return JSON.stringify([url.href, [...query].sort((a, b) =>
      a[0] === b[0] ? (a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0) : a[0] < b[0] ? -1 : 1)]);
  } catch {
    return raw;
  }
}

function midnight(timestamp) {
  const date = new Date(timestamp);
  return date.setHours(0, 0, 0, 0);
}

async function collectHistory(tree, now) {
  const keys = new Set();
  function walk(node) {
    if (node.unmodifiable === "managed" || node.folderType === "managed") return;
    if (node.url) keys.add(bookmarkKey(node.url));
    node.children?.forEach(walk);
  }
  tree.forEach(walk);

  const candidates = new Map();
  const maxResults = 10000;
  // Subdivide saturated intervals. Overlap at boundaries is harmless.
  async function search(startTime, endTime) {
    const items = await chromeCall("Search history", chrome.history.search,
      { text: "", startTime, endTime, maxResults });
    if (items.length >= maxResults) {
      if (endTime - startTime <= 1) throw new Error("Incomplete history");
      const middle = Math.floor((startTime + endTime) / 2);
      await search(startTime, middle);
      await search(middle, endTime);
      return;
    }
    for (const { url, lastVisitTime } of items) {
      if (!url || !Number.isFinite(lastVisitTime)) throw new Error("Incomplete history");
      if (keys.has(bookmarkKey(url))) {
        candidates.set(url, Math.max(lastVisitTime, candidates.get(url) ?? 0));
      }
    }
  }
  await search(now - HISTORY_WINDOW_MS, now + 1);
  const start = new Date(midnight(now));
  start.setDate(start.getDate() - 27);
  const entries = candidates.entries();
  const history = [];
  async function worker() {
    for (const [url, lastVisitTime] of entries) {
      const days = new Set();
      if (lastVisitTime >= start) {
        const visits = await chromeCall("Read visits", chrome.history.getVisits, { url });
        for (const { visitTime } of visits) {
          if (!Number.isFinite(visitTime)) throw new Error("Incomplete visits");
          if (visitTime >= start && visitTime <= now) days.add(midnight(visitTime));
        }
        if (!days.has(midnight(lastVisitTime))) throw new Error("Incomplete visits");
      }
      history.push({ url, lastVisitTime, activeDays: [...days] });
    }
  }
  await Promise.all(Array.from({ length: Math.min(6, candidates.size) }, worker));
  return history;
}

async function collectPayload() {
  const tree = await chrome.bookmarks.getTree();
  const collectedAt = Date.now();
  const payload = {
    browser: "chrome", extensionVersion: chrome.runtime.getManifest().version,
    tree, collectedAt, history: [], historyComplete: false,
  };
  try {
    payload.history = await collectHistory(tree, collectedAt);
    payload.historyComplete = true;
  } catch {
    // The app warns and skips both collections. Never infer inactivity.
  }
  return payload;
}

// Refuse stale plans and interrupted replays before deleting any copies.
// Ignore volatile metadata such as dateLastUsed.
async function treeDigest(tree) {
  const json = JSON.stringify(tree, ["id", "title", "url", "children", "unmodifiable", "folderType"]);
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(json));
  return Array.from(new Uint8Array(bytes)).join(".");
}

async function sendBookmarks() {
  els.send.disabled = true;
  setStatus("Collecting bookmarks…");
  try {
    const info = await api("GET", "/ping");
    if (!info.managedCopies) throw new Error("Update Maruko before sending bookmarks.");
    const payload = await collectPayload();
    setStatus("Sending to Maruko…");
    const { sessionId } = await api("POST", "/session", payload);
    await chrome.storage.local.set({ sessionId, digest: await treeDigest(payload.tree) });
    startPolling(sessionId);
  } catch (error) {
    setStatus(error.message, "error");
    els.send.disabled = false;
  }
}

// --- Polling & applying -------------------------------------------------

function startPolling(sessionId) {
  stopPolling();
  const tick = () => poll(sessionId).catch((error) => {
    stopPolling();
    setStatus(error.message, "error");
    els.send.disabled = false;
  });
  pollTimer = setInterval(tick, POLL_INTERVAL_MS);
  tick();
}

function stopPolling() {
  if (pollTimer) {
    clearInterval(pollTimer);
    pollTimer = null;
  }
}

async function poll(sessionId) {
  if (applying) return;
  const { status, ops } = await api("GET", `/session/${sessionId}`);

  switch (status) {
    case "analyzing":
      els.send.disabled = true;
      setStatus("Maruko is analyzing…");
      break;
    case "awaitingConfirmation":
      els.send.disabled = true;
      setStatus("Review the plan in Maruko and click Apply via Extension.");
      break;
    case "opsReady":
    case "applying":
      if (ops && !applying) {
        stopPolling();
        await applyAndReport(sessionId, ops);
      } else {
        els.send.disabled = true;
        setStatus("Waiting for Maruko to send the operations…");
      }
      break;
    case "applied":
      stopPolling();
      await chrome.storage.local.remove(["sessionId", "digest"]);
      els.send.disabled = false;
      setStatus("Done. Bookmarks formatted.", "ok");
      break;
    case "failed":
    case "cancelled":
      stopPolling();
      await chrome.storage.local.remove(["sessionId", "digest"]);
      els.send.disabled = false;
      setStatus(status === "failed" ? "Maruko reported a failure." : "Cancelled in Maruko.", status === "failed" ? "error" : "");
      break;
  }
}

async function applyAndReport(sessionId, ops) {
  applying = true;
  els.send.disabled = true;
  els.keepOpen.hidden = false;
  try {
    const { digest } = await chrome.storage.local.get("digest");
    if (!digest || digest !== await treeDigest(await chrome.bookmarks.getTree())) {
      throw new Error("Bookmarks changed since preview. Send bookmarks again.");
    }
    const result = await applyOps(ops);
    await api("POST", `/session/${sessionId}/result`, result);
    await chrome.storage.local.remove(["sessionId", "digest"]);
    if (result.ok) {
      setStatus("Done. Bookmarks formatted.", "ok");
    } else {
      setStatus(`Finished with ${result.errors.length} errors: ${result.errors[0].message}`, "error");
    }
  } catch (error) {
    const message = String(error.message || error);
    try {
      await api("POST", `/session/${sessionId}/result`, failureResult(message));
      await chrome.storage.local.remove(["sessionId", "digest"]);
    } catch {
      // Keep the session id so reopening the popup can try to report or apply again.
    }
    setStatus(`Applying failed: ${message}`, "error");
  } finally {
    applying = false;
    els.keepOpen.hidden = true;
    els.send.disabled = false;
  }
}

async function applyOps(ops) {
  const errors = [];
  const counts = { created: 0, deleted: 0, retitled: 0, moved: 0 };
  const creates = ops.creates ?? [];
  const total = creates.length + ops.deletes.length + ops.retitles.length + ops.moves.length + ops.reorders.length;
  let done = 0;
  const progress = () => setStatus(`Applying ${++done} of ${total}…`);

  for (const id of ops.deletes) {
    setStatus(`Deleting bookmark ${done + 1} of ${total}…`);
    try {
      await chromeCall("Delete bookmark", chrome.bookmarks.remove, id);
      counts.deleted++;
    } catch (error) {
      errors.push({ op: "delete", id, message: String(error.message || error) });
    }
    progress();
  }

  for (const { id, title } of ops.retitles) {
    setStatus(`Renaming bookmark ${done + 1} of ${total}…`);
    try {
      await chromeCall("Rename bookmark", chrome.bookmarks.update, id, { title });
      counts.retitled++;
    } catch (error) {
      errors.push({ op: "retitle", id, message: String(error.message || error) });
    }
    progress();
  }

  // Must run before the reorders loop below: reorders only reindex within a
  // folder's already-existing children, so a bookmark relocated here needs
  // to have landed in its destination folder first.
  for (const { id, toFolderId } of ops.moves) {
    setStatus(`Moving bookmark ${done + 1} of ${total}…`);
    try {
      await chromeCall("Move bookmark", chrome.bookmarks.move, id, { parentId: toFolderId });
      counts.moved++;
    } catch (error) {
      errors.push({ op: "move", id, message: String(error.message || error) });
    }
    progress();
  }

  for (const { folderId, orderedChildIds } of ops.reorders) {
    const folderNumber = done + 1;
    setStatus(`Reordering folder ${folderNumber} of ${total}…`);
    try {
      // Work against the live tree: ids may have vanished, and moving
      // within the same parent shifts indices, so update a local order model
      // after every move instead of re-reading the whole folder repeatedly.
      const existingChildren = await chromeCall("Read folder children", chrome.bookmarks.getChildren, folderId);
      const existing = new Set(existingChildren.map((c) => c.id));
      const desired = orderedChildIds.filter((id) => existing.has(id));
      // Model Chrome's current order, then update that model after each
      // move. Starting from `desired` makes every item look as though it is
      // already at its target index and silently skips the entire reorder.
      const order = existingChildren.map((child) => child.id);
      for (let i = 0; i < desired.length; i++) {
        if (i % 10 === 0 || i === desired.length - 1) {
          setStatus(`Reordering folder ${folderNumber} of ${total}: ${i + 1} of ${desired.length}…`);
        }
        const currentIndex = order.indexOf(desired[i]);
        if (currentIndex === -1) continue;
        if (currentIndex !== i) {
          const [moved] = order.splice(currentIndex, 1);
          order.splice(i, 0, moved);
          await chromeCall("Move bookmark", chrome.bookmarks.move, moved, { parentId: folderId, index: i });
          counts.moved++;
        }
      }
    } catch (error) {
      errors.push({ op: "reorder", id: folderId, message: String(error.message || error) });
    }
    progress();
  }

  for (const create of creates) {
    try {
      await chromeCall("Create bookmark copy", chrome.bookmarks.create, create);
      counts.created++;
    } catch (error) {
      errors.push({ op: "create", id: create.parentId, message: String(error.message || error) });
    }
    progress();
  }

  return { ok: errors.length === 0, counts, errors };
}

// --- Startup ------------------------------------------------------------

async function init() {
  els.pairingSave.addEventListener("click", savePairing);
  els.pairingInput.addEventListener("keydown", (event) => {
    if (event.key === "Enter") savePairing();
  });
  els.send.addEventListener("click", sendBookmarks);
  els.repair.addEventListener("click", async (event) => {
    event.preventDefault();
    await chrome.storage.local.remove(["pairing", "sessionId"]);
    pairing = null;
    stopPolling();
    setStatus("");
    showPairing();
  });

  const stored = await chrome.storage.local.get(["pairing", "sessionId"]);
  if (!stored.pairing) {
    showPairing();
    return;
  }
  pairing = stored.pairing;
  showMain();

  try {
    await ping();
  } catch {
    setStatus("Maruko isn't reachable. Open the app and select Chrome Extension in its sidebar.", "error");
    return;
  }

  if (stored.sessionId) {
    setStatus("Resuming…");
    startPolling(stored.sessionId);
  } else {
    setStatus("Connected to Maruko.", "ok");
  }
}

init();
