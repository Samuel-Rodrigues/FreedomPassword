// Freedom Password — service worker (docs/DESIGN.md §16.1).
// The only part that talks to the Mac app (through Chrome native messaging). The site of every request is the tab's
// real address from Chrome, never what a page says. Nothing from the vault is stored here.

const HOST = "com.samuelrodrigues.freedompassword";
const APP_UNAVAILABLE = "app-unavailable";
const TIMEOUT_MS = 90_000; // Touch ID can take a while

let port = null;
let nextID = 1;
const pending = new Map();
// Logins typed on a page, waiting for the "save?" question after the page reloads (memory only, 60 s at most).
const pendingSaves = new Map();

function connect() {
  if (port) return port;
  port = chrome.runtime.connectNative(HOST);
  port.onMessage.addListener((message) => {
    const waiter = pending.get(message.id);
    if (!waiter) return;
    pending.delete(message.id);
    clearTimeout(waiter.timer);
    waiter.resolve(message);
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // read it, or Chrome logs it
    port = null;
    for (const [id, waiter] of pending) {
      clearTimeout(waiter.timer);
      waiter.resolve({ id, ok: false, error: APP_UNAVAILABLE });
    }
    pending.clear();
  });
  return port;
}

function ask(request) {
  return new Promise((resolve) => {
    const id = nextID++;
    const timer = setTimeout(() => {
      pending.delete(id);
      resolve({ id, ok: false, error: "O app do Mac não respondeu." });
    }, TIMEOUT_MS);
    pending.set(id, { resolve, timer });
    try {
      connect().postMessage({ ...request, id });
    } catch {
      pending.delete(id);
      clearTimeout(timer);
      resolve({ id, ok: false, error: APP_UNAVAILABLE });
    }
  });
}

function hostOf(url) {
  try {
    const host = new URL(url).hostname.toLowerCase();
    return host.startsWith("www.") ? host.slice(4) : host;
  } catch {
    return "";
  }
}

async function neverSites() {
  const { never = [] } = await chrome.storage.local.get("never");
  return never;
}

/// Sends the login to the page only if the tab is still on the site it was asked for (Touch ID can take a while,
/// and the tab may have moved on meanwhile). The content script checks the host once more on its side.
async function fillTab(tabId, credentials, expectedHost) {
  const tab = await chrome.tabs.get(tabId).catch(() => null);
  if (!tab || !expectedHost || hostOf(tab.url ?? "") !== expectedHost) throw new Error("site changed");
  await chrome.tabs.sendMessage(tabId, { type: "fp-fill", host: expectedHost, ...credentials }, { frameId: 0 });
}

/// Requests from the popup: { cmd, tabId, ... }. The URL comes from Chrome's tab record.
async function fromPopup(message) {
  const tab = message.tabId ? await chrome.tabs.get(message.tabId).catch(() => null) : null;
  const url = tab?.url ?? "";
  switch (message.cmd) {
    case "status": {
      const response = await ask({ type: "status" });
      return { ...response, site: hostOf(url) };
    }
    case "unlock":
    case "lock":
    case "openApp":
    case "generate":
      return ask({ type: message.cmd });
    case "copyText":
      return ask({ type: "copyText", password: message.text });
    case "logins":
      return ask({ type: "logins", url, query: message.query ?? "" });
    case "item":
    case "code":
      return ask({ type: message.cmd, itemID: message.itemID });
    case "copy":
      return ask({ type: "copy", itemID: message.itemID, field: message.field });
    case "fill": {
      const response = await ask({ type: "fill", itemID: message.itemID, url });
      if (response.ok && response.credentials && tab) {
        try {
          await fillTab(tab.id, response.credentials, hostOf(url));
        } catch {
          return { ...response, credentials: undefined, ok: false,
                   error: "A página mudou ou não tem campo de login. Nada foi preenchido." };
        }
      }
      return { ...response, credentials: undefined }; // the popup never sees the password
    }
    default:
      return { ok: false, error: "Pedido desconhecido." };
  }
}

/// Requests from a page's content script (top frame only). The URL is the sender tab's.
async function fromPage(message, sender) {
  if (!sender.tab || sender.frameId !== 0) return { ok: false };
  // `sender.url` is the asking document's own address and is always given for content scripts. `tab.url` (and
  // `chrome.tabs.get`) are empty without the "tabs" permission, which this extension does not ask for.
  const url = sender.url ?? sender.tab.url ?? "";
  const tabId = sender.tab.id;
  switch (message.cmd) {
    case "logins": {
      // A page only learns about its own site's logins, never the rest of the vault.
      const response = await ask({ type: "logins", url, query: "" });
      return { ...response, others: undefined };
    }
    case "unlock":
      return ask({ type: "unlock" });
    case "fill":
      // The answer goes back to the very document that asked: if the tab moved to another site meanwhile (Touch ID
      // can take a while), that document is gone and the answer is dropped. The content script checks its host too.
      return ask({ type: "fill", itemID: message.itemID, url });
    case "rememberLogin": {
      if (!message.password || (await neverSites()).includes(hostOf(url))) return { ok: true };
      pendingSaves.set(tabId, { host: hostOf(url), url, username: message.username ?? "", password: message.password, at: Date.now() });
      return { ok: true };
    }
    case "pendingSave": {
      const saved = pendingSaves.get(tabId);
      if (!saved || Date.now() - saved.at > 60_000 || saved.host !== hostOf(url)) {
        pendingSaves.delete(tabId);
        return { ok: true };
      }
      const check = await ask({ type: "checkSave", url: saved.url, username: saved.username, password: saved.password });
      if (!check.ok || check.saveOutcome === "unchanged") {
        pendingSaves.delete(tabId);
        return { ok: true };
      }
      return { ok: true, offer: check.saveOutcome, host: saved.host, username: saved.username };
    }
    case "answerSave": {
      const saved = pendingSaves.get(tabId);
      pendingSaves.delete(tabId);
      if (message.answer === "never" && saved) {
        const never = await neverSites();
        await chrome.storage.local.set({ never: [...new Set([...never, saved.host])] });
        return { ok: true };
      }
      if (message.answer !== "save" || !saved) return { ok: true };
      return ask({ type: "save", url: saved.url, username: saved.username, password: saved.password });
    }
    default:
      return { ok: false };
  }
}

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id) return false;
  const work = sender.tab ? fromPage(message, sender) : fromPopup(message);
  work.then(sendResponse, () => sendResponse({ ok: false, error: APP_UNAVAILABLE }));
  return true; // answer asynchronously
});

chrome.tabs.onRemoved.addListener((tabId) => pendingSaves.delete(tabId));
