// Freedom Password — content script (docs/DESIGN.md §16.2, screens 5 and 6).
// Shows the shield in login fields, the list of the site's logins, fills the chosen one, and offers to save a login
// typed on the page. Everything we draw lives in a closed Shadow DOM, so the page can neither read nor change it.
// Passwords arrive only after the user picks a login, and only for the tab's real site (checked by the app).
(() => {
  if (window.top !== window || window.__freedomPassword) return;
  window.__freedomPassword = true;

  const APP_UNAVAILABLE = "app-unavailable";
  const send = (message) =>
    new Promise((resolve) => {
      try {
        chrome.runtime.sendMessage(message, (response) => {
          void chrome.runtime.lastError;
          resolve(response ?? { ok: false, error: APP_UNAVAILABLE });
        });
      } catch {
        resolve({ ok: false, error: APP_UNAVAILABLE });
      }
    });

  // ---- Our own layer ---------------------------------------------------------------------------------------------

  const host = document.createElement("freedom-password-ui");
  host.style.cssText = "all: initial; position: fixed; inset: 0 auto auto 0; z-index: 2147483647; width: 0; height: 0;";
  const shadow = host.attachShadow({ mode: "closed" });
  shadow.innerHTML = `<style>
    :host { all: initial; }
    * { box-sizing: border-box; font-family: -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif; }
    .shield { position: fixed; width: 24px; height: 24px; border: 0; border-radius: 6px; padding: 0; cursor: pointer;
      background: linear-gradient(#2B5283, #1C3354); display: flex; align-items: center; justify-content: center; }
    .shield:focus-visible, .opt:focus-visible, button:focus-visible, a:focus-visible { outline: 2px solid #3D6A9E; outline-offset: 2px; }
    .menu { position: fixed; width: 300px; max-height: 320px; overflow: auto; background: var(--bg); color: var(--fg);
      border-radius: 10px; padding: 6px; font-size: 14px; line-height: 1.4;
      box-shadow: 0 8px 28px rgba(0,0,0,.18), 0 0 0 1px var(--line); }
    .head { display: flex; align-items: center; gap: 6px; padding: 4px 8px 6px; font-size: 12px; color: var(--muted); }
    .opt { display: flex; align-items: center; gap: 10px; min-height: 48px; padding: 0 10px; border-radius: 8px; cursor: pointer; }
    .opt[aria-selected="true"] { background: var(--sel); }
    .opt .t { font-weight: 500; } .opt .u { font-size: 12.5px; color: var(--muted); }
    .ico { width: 28px; height: 28px; border-radius: 7px; background: #0A84FF22; color: var(--icon); display: flex;
      align-items: center; justify-content: center; flex-shrink: 0; }
    .hint { border-top: 1px solid var(--line); margin-top: 4px; padding: 8px 10px 4px; font-size: 12.5px; color: var(--muted); }
    .msg { padding: 10px; color: var(--fg); } .err { color: var(--danger); }
    .card { position: fixed; top: 12px; right: 12px; width: 320px; background: var(--bg); color: var(--fg); border-radius: 12px;
      padding: 14px; display: flex; flex-direction: column; gap: 10px; font-size: 14px;
      box-shadow: 0 10px 32px rgba(0,0,0,.2), 0 0 0 1px var(--line); }
    .card .row { display: flex; align-items: center; gap: 10px; } .card strong { flex: 1; }
    .grid { display: grid; grid-template-columns: 70px 1fr; gap: 4px 8px; font-size: 13px; }
    .grid span:nth-child(odd) { color: var(--muted); }
    .actions { display: flex; gap: 8px; justify-content: flex-end; }
    button.b { min-height: 34px; padding: 0 14px; border-radius: 8px; border: 1px solid var(--line); background: var(--bg);
      color: var(--fg); font: inherit; cursor: pointer; }
    button.b.primary { background: var(--accent); border-color: var(--accent); color: #fff; font-weight: 600; }
    button.x { width: 32px; height: 32px; border: 0; background: transparent; color: var(--muted); border-radius: 6px; cursor: pointer; font-size: 16px; }
    a.never { font-size: 12.5px; color: var(--link); align-self: flex-start; }
    .logo { width: 22px; height: 22px; border-radius: 6px; background: linear-gradient(#2B5283, #1C3354); display: flex;
      align-items: center; justify-content: center; flex-shrink: 0; }
    :host, .menu, .card { --bg: #FFFFFF; --fg: #1C1C1E; --muted: #6C6C70; --line: rgba(0,0,0,.1); --sel: #1E3A5F14;
      --accent: #1E3A5F; --link: #1E3A5F; --icon: #0A6BD6; --danger: #B91C1C; }
    @media (prefers-color-scheme: dark) {
      :host, .menu, .card { --bg: #2A2A2C; --fg: #F2F2F7; --muted: #A1A1A6; --line: rgba(255,255,255,.14); --sel: #8DB4E22E;
        --accent: #3D6A9E; --link: #8DB4E2; --icon: #8DB4E2; --danger: #F87171; }
    }
  </style><div id="layer"></div>`;
  const layer = shadow.getElementById("layer");
  const SHIELD = `<svg width="13" height="13" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2.5 4.5 5.5v6c0 4.6 3.1 8.4 7.5 10 4.4-1.6 7.5-5.4 7.5-10v-6z" fill="#fff"/></svg>`;
  const USER = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" aria-hidden="true"><circle cx="10" cy="8" r="3.5"/><path d="M3.5 19.5c.8-3.3 3.3-5 6.5-5 1.3 0 2.5.3 3.5.8"/></svg>`;
  const el = (tag, attrs = {}, text) => {
    const node = document.createElement(tag);
    for (const [key, value] of Object.entries(attrs)) node.setAttribute(key, value);
    if (text !== undefined) node.textContent = text;
    return node;
  };
  const attach = () => { if (!host.isConnected) document.documentElement.appendChild(host); };

  // ---- Login fields ----------------------------------------------------------------------------------------------

  const visible = (input) => {
    const box = input.getBoundingClientRect();
    const style = getComputedStyle(input);
    return box.width > 0 && box.height > 0 && style.visibility !== "hidden" && style.display !== "none" && !input.disabled;
  };
  const usernameFor = (password) => {
    const scope = password.form ?? document;
    const fields = [...scope.querySelectorAll("input")].filter((input) =>
      ["text", "email", "tel", ""].includes(input.type) && visible(input));
    const byAutocomplete = fields.find((input) => /username|email/.test(input.autocomplete));
    if (byAutocomplete) return byAutocomplete;
    const before = fields.filter((input) => input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING);
    return before.at(-1) ?? null;
  };
  // Sites that ask for the e-mail or phone first and the password on a later screen (Binance, Google, Microsoft…).
  const IDENTIFIER_HINT = /user|login|e-?mail|phone|account|ident|conta|usu[aá]rio|celular|telefone|cpf/i;
  const LOGIN_PAGE = /log-?in|sign-?in|signin|auth|entrar|acessar|acesso/i;
  const LOGIN_BUTTON = /^\s*(log ?in|sign ?in|entrar|acessar|next|continue|continuar|pr[oó]ximo|avan[cç]ar)\s*$/i;
  const looksLikeIdentifier = (input) => {
    if (!["text", "email", "tel", ""].includes(input.type) || input.readOnly || !visible(input)) return false;
    if (/username|email|webauthn/.test(input.autocomplete)) return true;
    if (input.closest('[role="search"]') || /search|busca|^q$/i.test(input.name)) return false;
    const label = [input.name, input.id, input.placeholder, input.getAttribute("aria-label")].join(" ");
    return input.type === "email" || IDENTIFIER_HINT.test(label);
  };
  const hasLoginButton = (scope) =>
    [...scope.querySelectorAll('button, input[type="submit"], [role="button"]')]
      .some((button) => LOGIN_BUTTON.test(button.textContent || button.value || ""));
  // In a form, the form itself must have a sign-in button (a newsletter box on a login page does not count);
  // without a form, the page must look like a sign-in page.
  const looksLikeLoginStep = (input) => input.form
    ? hasLoginButton(input.form)
    : LOGIN_PAGE.test(location.pathname + " " + document.title) || hasLoginButton(document);
  const identifierFields = () =>
    [...document.querySelectorAll("input")].filter((input) => looksLikeIdentifier(input) &&
      [...(input.form ?? document).querySelectorAll("input")].filter(looksLikeIdentifier).length === 1 &&
      looksLikeLoginStep(input));
  const loginFields = () => {
    const passwords = [...document.querySelectorAll('input[type="password"]')].filter(visible);
    const fields = new Set();
    for (const password of passwords) {
      fields.add(password);
      const username = usernameFor(password);
      if (username) fields.add(username);
    }
    if (passwords.length === 0) identifierFields().forEach((input) => fields.add(input));
    return [...fields].filter((input) => input.getBoundingClientRect().width >= 120);
  };
  // Another password manager's button at the field's edge (1Password draws one): ours goes just left of it.
  const otherButtonOffset = () => (document.querySelector("com-1password-button") ? 30 : 0);

  // One shield per field, kept over the field's right edge.
  const shields = new Map();
  function placeShields() {
    const fields = loginFields();
    for (const [field, shield] of shields) {
      if (!fields.includes(field) || !field.isConnected) { shield.remove(); shields.delete(field); }
    }
    for (const field of fields) {
      let shield = shields.get(field);
      if (!shield) {
        attach();
        shield = el("button", { class: "shield", type: "button", "aria-label": "Freedom Password: logins deste site",
                                "aria-haspopup": "listbox", "aria-expanded": "false", tabindex: "-1" });
        shield.innerHTML = SHIELD;
        shield.addEventListener("mousedown", (event) => event.preventDefault()); // keep focus in the field
        shield.addEventListener("click", () => openMenu(field));
        layer.appendChild(shield);
        shields.set(field, shield);
        field.addEventListener("keydown", (event) => {
          if (event.key === "ArrowDown" && !menu) { event.preventDefault(); openMenu(field); }
        });
      }
      const box = field.getBoundingClientRect();
      shield.style.left = `${box.right - 29 - otherButtonOffset()}px`;
      shield.style.top = `${box.top + (box.height - 24) / 2}px`;
      shield.style.display = box.bottom < 0 || box.top > innerHeight ? "none" : "flex";
    }
  }
  let scheduled = false;
  const schedule = () => {
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(() => { scheduled = false; placeShields(); if (menu) positionMenu(); });
  };
  addEventListener("scroll", schedule, true);
  addEventListener("resize", schedule);
  new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, attributes: true,
                                                                     attributeFilter: ["type", "style", "class", "hidden"] });
  schedule();

  // ---- The list under the field ----------------------------------------------------------------------------------

  let menu = null;
  let menuField = null;
  let options = [];
  let selected = 0;

  function closeMenu() {
    menu?.remove();
    menu = null;
    shields.get(menuField)?.setAttribute("aria-expanded", "false");
    menuField = null;
    removeEventListener("keydown", menuKeys, true);
    removeEventListener("mousedown", outside, true);
  }
  const outside = (event) => { if (!event.composedPath().includes(host)) closeMenu(); };
  function positionMenu() {
    const box = menuField.getBoundingClientRect();
    menu.style.left = `${Math.min(box.left, innerWidth - 310)}px`;
    menu.style.top = `${box.bottom + 6}px`;
  }
  function select(index) {
    selected = Math.max(0, Math.min(index, options.length - 1));
    options.forEach((option, i) => option.node.setAttribute("aria-selected", String(i === selected)));
    options[selected]?.node.scrollIntoView({ block: "nearest" });
  }
  function menuKeys(event) {
    if (!menu) return;
    if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); closeMenu(); }
    else if (event.key === "ArrowDown") { event.preventDefault(); select(selected + 1); }
    else if (event.key === "ArrowUp") { event.preventDefault(); select(selected - 1); }
    else if (event.key === "Enter" && options[selected]) { event.preventDefault(); event.stopPropagation(); options[selected].run(); }
  }

  async function openMenu(field) {
    closeMenu();
    attach();
    menuField = field;
    menu = el("div", { class: "menu", role: "listbox", "aria-label": "Logins deste site" });
    const head = el("div", { class: "head" });
    const logo = el("span", { class: "logo" });
    logo.innerHTML = SHIELD;
    head.append(logo, el("span", {}, `Freedom Password · ${location.hostname.replace(/^www\./, "")}`));
    menu.append(head, el("div", { class: "msg" }, "Carregando…"));
    layer.appendChild(menu);
    positionMenu();
    shields.get(field)?.setAttribute("aria-expanded", "true");
    addEventListener("keydown", menuKeys, true);
    addEventListener("mousedown", outside, true);
    render(await send({ cmd: "logins" }));
  }

  function render(response) {
    if (!menu) return;
    [...menu.querySelectorAll(".msg, .opt, .hint")].forEach((node) => node.remove());
    options = [];
    if (!response.ok) {
      if (response.error === APP_UNAVAILABLE) {
        menu.append(el("div", { class: "msg" }, "Abra o app Freedom Password no Mac e ligue Ajustes › Segurança › Permitir a extensão do Chrome."));
      } else if (response.state === "locked") {
        addOption("O cofre está bloqueado", "Desbloquear com Touch ID", async () => {
          const result = await send({ cmd: "unlock" });
          if (result.ok) render(await send({ cmd: "logins" }));
          else showError(result.error);
        });
      } else {
        menu.append(el("div", { class: "msg err" }, response.error ?? "Não foi possível falar com o app."));
      }
    } else if (!response.suggestions?.length) {
      menu.append(el("div", { class: "msg" }, "Nenhum login salvo para este site. Use o botão da extensão para buscar."));
    } else {
      for (const login of response.suggestions) {
        addOption(login.title, login.username || "Sem usuário", () => fill(login.id));
      }
      menu.append(el("div", { class: "hint" }, "↑↓ escolher · Enter preencher · Esc fechar"));
    }
    select(0);
  }

  function addOption(title, subtitle, run) {
    const node = el("div", { class: "opt", role: "option", "aria-selected": "false" });
    const icon = el("span", { class: "ico" });
    icon.innerHTML = USER;
    const text = el("span", {});
    text.append(el("div", { class: "t" }, title), el("div", { class: "u" }, subtitle));
    node.append(icon, text);
    node.addEventListener("mousedown", (event) => event.preventDefault());
    node.addEventListener("click", run);
    menu.insertBefore(node, menu.querySelector(".hint"));
    options.push({ node, run });
  }
  const showError = (message) => {
    if (!menu) return;
    menu.querySelector(".msg.err")?.remove();
    menu.append(el("div", { class: "msg err", role: "alert" }, message ?? "Não foi possível."));
  };

  async function fill(itemID) {
    const field = menuField;
    const askedHost = location.hostname;
    const result = await send({ cmd: "fill", itemID });
    if (!result.ok || !result.credentials) { showError(result.error); return; }
    if (location.hostname !== askedHost || !field?.isConnected) { showError("A página mudou. Nada foi preenchido."); return; }
    fillFields(field, result.credentials);
    closeMenu();
  }

  // ---- Filling ---------------------------------------------------------------------------------------------------

  const setValue = (input, value) => {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
    input.focus();
    setter.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  };
  function fillFields(near, { username, password }) {
    const passwords = [...document.querySelectorAll('input[type="password"]')].filter(visible);
    const target = near?.type === "password" ? near : passwords.find((p) => !near?.form || p.form === near.form) ?? passwords[0];
    if (!target) {
      // First screen of a two-step login: only the e-mail or phone; the password comes on the next screen.
      const user = near && looksLikeIdentifier(near) ? near : identifierFields()[0];
      if (!user || !username) return false;
      setValue(user, username);
      return true;
    }
    const user = usernameFor(target);
    if (user && username) setValue(user, username);
    if (password) setValue(target, password);
    return true;
  }
  chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (sender.id !== chrome.runtime.id || message.type !== "fp-fill") return false;
    if (location.hostname.replace(/^www\./, "").toLowerCase() !== message.host) { sendResponse({ ok: false }); return false; }
    const done = fillFields(document.activeElement instanceof HTMLInputElement ? document.activeElement : null, message);
    sendResponse({ ok: done });
    return false;
  });

  // ---- Offer to save ---------------------------------------------------------------------------------------------

  function remember(form) {
    const password = [...(form ?? document).querySelectorAll('input[type="password"]')].find((p) => p.value);
    if (!password) return;
    const user = usernameFor(password);
    void send({ cmd: "rememberLogin", username: user?.value ?? "", password: password.value });
    setTimeout(askToSave, 1500); // pages that do not reload after signing in
  }
  addEventListener("submit", (event) => remember(event.target), true);
  addEventListener("keydown", (event) => {
    if (event.key === "Enter" && event.target instanceof HTMLInputElement && event.target.type === "password") remember(event.target.form);
  }, true);
  addEventListener("click", (event) => {
    const button = event.target instanceof Element ? event.target.closest('button, input[type="submit"]') : null;
    if (button && (button.type === "submit" || !button.closest("form"))) remember(button.closest("form"));
  }, true);

  let card = null;
  async function askToSave() {
    if (card) return;
    const offer = await send({ cmd: "pendingSave" });
    if (!offer.ok || !offer.offer || card) return;
    attach();
    card = el("section", { class: "card", role: "dialog", "aria-labelledby": "fp-save-title" });
    const row = el("div", { class: "row" });
    const logo = el("span", { class: "logo" });
    logo.innerHTML = SHIELD;
    const close = el("button", { class: "x", type: "button", "aria-label": "Fechar" }, "✕");
    row.append(logo, el("strong", { id: "fp-save-title" },
      offer.offer === "updated" ? "Atualizar a senha no Freedom Password?" : "Salvar no Freedom Password?"), close);
    const grid = el("div", { class: "grid" });
    grid.append(el("span", {}, "Site"), el("span", {}, offer.host), el("span", {}, "Usuário"),
                el("span", {}, offer.username || "—"), el("span", {}, "Senha"), el("span", {}, "••••••••••"));
    const actions = el("div", { class: "actions" });
    const later = el("button", { class: "b", type: "button" }, "Agora não");
    const save = el("button", { class: "b primary", type: "button" }, offer.offer === "updated" ? "Atualizar" : "Salvar");
    actions.append(later, save);
    const never = el("a", { class: "never", href: "#" }, "Nunca oferecer neste site");
    card.append(row, grid, actions, never);
    layer.appendChild(card);
    save.focus();
    const timer = setTimeout(() => answer("later"), 20_000);
    async function answer(choice) {
      clearTimeout(timer);
      const result = await send({ cmd: "answerSave", answer: choice });
      if (choice === "save" && !result.ok) {
        card?.querySelector(".err")?.remove();
        card?.insertBefore(el("div", { class: "msg err", role: "alert" }, result.error ?? "Não foi possível salvar."), actions);
        return;
      }
      card?.remove();
      card = null;
    }
    save.addEventListener("click", () => answer("save"));
    later.addEventListener("click", () => answer("later"));
    close.addEventListener("click", () => answer("later"));
    never.addEventListener("click", (event) => { event.preventDefault(); answer("never"); });
    card.addEventListener("keydown", (event) => { if (event.key === "Escape") answer("later"); });
  }
  askToSave();
})();
