// Freedom Password — popup (docs/DESIGN.md §16.2, screens 1 to 4). Every answer comes from the Mac app through the
// service worker; the popup never receives a password (filling happens in the page, copying in the app).

const APP_UNAVAILABLE = "app-unavailable";
const $ = (id) => document.getElementById(id);
const ICONS = {
  user: '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" aria-hidden="true"><circle cx="10" cy="8" r="3.5"/><path d="M3.5 19.5c.8-3.3 3.3-5 6.5-5 1.3 0 2.5.3 3.5.8"/></svg>',
  key: '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" aria-hidden="true"><circle cx="8" cy="14" r="4"/><path d="m11 11 8-8M16 6l2 2M14 8l2 2"/></svg>',
  copy: '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" aria-hidden="true"><rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/></svg>',
  check: '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--success)" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m5 12.5 4.5 4.5L19 7"/></svg>',
};
const SCREENS = ["loading", "unavailable", "novault", "locked", "list", "item", "generator"];

let tabId = null;
let rows = [];
let selected = 0;
let current = null; // item on screen
let codeTimer = null;
let toastTimer = null;

const send = (message) =>
  new Promise((resolve) => {
    chrome.runtime.sendMessage({ ...message, tabId }, (response) => {
      void chrome.runtime.lastError;
      resolve(response ?? { ok: false, error: APP_UNAVAILABLE });
    });
  });

function show(screen) {
  for (const name of SCREENS) $(name).hidden = name !== screen;
  $("tabs").hidden = !["list", "generator"].includes(screen);
  $("lock").hidden = !["list", "item", "generator"].includes(screen);
  const onGenerator = screen === "generator";
  for (const [tab, active] of [["tab-logins", !onGenerator], ["tab-generator", onGenerator]]) {
    if (active) $(tab).setAttribute("aria-current", "page");
    else $(tab).removeAttribute("aria-current");
  }
}

function toast(text, ok = true) {
  const node = $("toast");
  node.innerHTML = ok ? ICONS.check : "";
  node.append(document.createTextNode(text));
  node.classList.toggle("bad", !ok);
  node.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (node.hidden = true), 3000);
}

/// Routes any failure: app missing, no vault, locked, or a message to show.
function handleFailure(response, errorNode) {
  if (response.error === APP_UNAVAILABLE) return show("unavailable");
  if (response.state === "noVault") return show("novault");
  if (response.state === "locked") return show("locked");
  if (errorNode) {
    errorNode.textContent = response.error ?? "Não foi possível.";
    errorNode.hidden = false;
  } else {
    toast(response.error ?? "Não foi possível.", false);
  }
}

async function start() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  tabId = tab?.id ?? null;
  show("loading");
  const status = await send({ cmd: "status" });
  $("site").textContent = status.site ?? "";
  if (!status.ok) return handleFailure(status);
  if (status.state === "noVault") return show("novault");
  if (status.state === "locked") {
    $("unlock").textContent = status.touchID ? "Desbloquear com Touch ID" : "Desbloquear no app do Mac";
    show("locked");
    $("unlock").focus();
    return;
  }
  openList();
}

// ---- List ---------------------------------------------------------------------------------------------------------

async function openList() {
  show("list");
  $("query").focus();
  await loadList();
}

let searchTimer = null;
$("query").addEventListener("input", () => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(loadList, 150);
});

async function loadList() {
  const query = $("query").value.trim();
  const response = await send({ cmd: "logins", query });
  if (!response.ok) return handleFailure(response);
  const results = $("results");
  results.replaceChildren();
  rows = [];
  if (response.suggestions?.length) {
    results.append(section(`Para ${response.site}`));
    response.suggestions.forEach((login) => results.append(row(login, true)));
  }
  if (response.others?.length) {
    results.append(section(query ? "Resultados" : "Todos os logins"));
    response.others.forEach((login) => results.append(row(login, false)));
  }
  if (!rows.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = query ? "Nenhum login encontrado. Tente o nome do site, do serviço ou o usuário."
                              : "Nenhum login salvo ainda. Salve logins no app Freedom Password.";
    results.append(empty);
  }
  select(0);
}

function section(text) {
  const node = document.createElement("div");
  node.className = "section";
  node.textContent = text;
  return node;
}

function row(login, forSite) {
  const node = document.createElement("div");
  node.className = "row-item";
  node.setAttribute("role", "option");
  node.innerHTML = `<span class="ico">${ICONS.user}</span><span class="text"><span class="title"></span><span class="user"></span></span><span class="quick"></span>`;
  node.querySelector(".title").textContent = login.title;
  node.querySelector(".user").textContent = login.username || "Sem usuário";
  const quick = node.querySelector(".quick");
  if (login.username) quick.append(iconButton(ICONS.user, `Copiar usuário de ${login.title}`, () => copy(login.id, "username")));
  if (login.hasPassword) quick.append(iconButton(ICONS.key, `Copiar senha de ${login.title}`, () => copy(login.id, "password")));
  if (forSite) {
    const fillButton = document.createElement("button");
    fillButton.type = "button";
    fillButton.className = "button primary fill";
    fillButton.textContent = "Preencher";
    fillButton.addEventListener("click", (event) => { event.stopPropagation(); fill(login.id); });
    quick.append(fillButton);
  }
  const index = rows.length;
  node.addEventListener("mouseenter", () => select(index));
  node.addEventListener("click", () => openItem(login.id));
  rows.push({ node, login, forSite });
  return node;
}

function iconButton(svg, label, action) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "icon-button";
  button.setAttribute("aria-label", label);
  button.title = label;
  button.innerHTML = svg;
  button.addEventListener("click", (event) => { event.stopPropagation(); action(); });
  return button;
}

function select(index) {
  if (!rows.length) return;
  selected = Math.max(0, Math.min(index, rows.length - 1));
  rows.forEach((entry, i) => entry.node.setAttribute("aria-selected", String(i === selected)));
  rows[selected].node.scrollIntoView({ block: "nearest" });
}

$("list").addEventListener("keydown", (event) => {
  if (event.key === "ArrowDown") { event.preventDefault(); select(selected + 1); }
  else if (event.key === "ArrowUp") { event.preventDefault(); select(selected - 1); }
  else if (event.key === "Enter" && rows[selected]) {
    event.preventDefault();
    const entry = rows[selected];
    entry.forSite ? fill(entry.login.id) : openItem(entry.login.id);
  }
});

// ---- Actions ------------------------------------------------------------------------------------------------------

async function fill(itemID, errorNode) {
  const response = await send({ cmd: "fill", itemID });
  if (!response.ok) return handleFailure(response, errorNode);
  window.close();
}

async function copy(itemID, field) {
  const response = await send({ cmd: "copy", itemID, field });
  if (!response.ok) return handleFailure(response);
  const seconds = field === "username" ? "" : " · o Mac limpa depois";
  toast(`${field === "username" ? "Usuário copiado" : field === "password" ? "Senha copiada" : "Código copiado"}${seconds}`);
}

// ---- Item ---------------------------------------------------------------------------------------------------------

async function openItem(itemID) {
  const response = await send({ cmd: "item", itemID });
  if (!response.ok) return handleFailure(response);
  current = response.item;
  $("item-title").textContent = current.title;
  $("item-user").textContent = current.username || "—";
  $("item-password-row").hidden = !current.hasPassword;
  $("item-code-row").hidden = !current.hasCode;
  $("code").hidden = true;
  $("code-left").textContent = "";
  $("show-code").hidden = false;
  $("item-error").hidden = true;
  const sites = $("item-sites");
  sites.replaceChildren(...(response.sites ?? []).map((site) => Object.assign(document.createElement("span"), { textContent: site })));
  show("item");
  $("item-fill").focus();
}

async function showCode() {
  const response = await send({ cmd: "code", itemID: current.id });
  if (!response.ok) return handleFailure(response, $("item-error"));
  $("show-code").hidden = true;
  $("code").hidden = false;
  $("code").textContent = `${response.code.code.slice(0, 3)} ${response.code.code.slice(3)}`;
  let left = response.code.remaining;
  $("code-left").textContent = `${left} s`;
  clearInterval(codeTimer);
  codeTimer = setInterval(() => {
    left -= 1;
    if (left <= 0) { clearInterval(codeTimer); showCode(); return; }
    $("code-left").textContent = `${left} s`;
  }, 1000);
}

for (const button of document.querySelectorAll("[data-copy]")) {
  button.innerHTML = ICONS.copy;
  button.addEventListener("click", () => current && copy(current.id, button.dataset.copy));
}
$("show-code").addEventListener("click", showCode);
$("back").addEventListener("click", () => { clearInterval(codeTimer); openList(); });
$("item-fill").addEventListener("click", () => current && fill(current.id, $("item-error")));
$("item-open").addEventListener("click", () => send({ cmd: "openApp" }));

// ---- Generator ----------------------------------------------------------------------------------------------------

async function generate() {
  const response = await send({ cmd: "generate" });
  if (!response.ok) return handleFailure(response);
  $("generated").textContent = response.generated;
}
$("regenerate").addEventListener("click", generate);
$("copy-generated").addEventListener("click", async () => {
  // Copied by the Mac app, like any secret: hidden from clipboard history apps and cleared later.
  const response = await send({ cmd: "copyText", text: $("generated").textContent });
  if (!response.ok) return handleFailure(response);
  toast("Senha copiada · o Mac limpa depois");
});
$("tab-generator").addEventListener("click", () => { show("generator"); generate(); });
$("tab-logins").addEventListener("click", openList);

// ---- Locked, missing app ------------------------------------------------------------------------------------------

$("unlock").addEventListener("click", async () => {
  $("unlock").disabled = true;
  $("locked-error").hidden = true;
  const response = await send({ cmd: "unlock" });
  $("unlock").disabled = false;
  if (response.ok && response.state === "unlocked") return openList();
  handleFailure(response, $("locked-error"));
});
$("open-app").addEventListener("click", () => send({ cmd: "openApp" }));
$("open-app-novault").addEventListener("click", () => send({ cmd: "openApp" }));
$("retry").addEventListener("click", start);
$("lock").addEventListener("click", async () => {
  await send({ cmd: "lock" });
  start();
});

start();
