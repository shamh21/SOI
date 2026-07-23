(() => {
  const config = window.CODEX_IPHONE_CONFIG || {};
  const tokenStorageKey = "codexIphoneToken";
  const sessionStorageKey = "codexIphoneSessionId";
  let memoryToken = "";

  function readStoredToken() {
    try {
      return window.localStorage.getItem(tokenStorageKey) || memoryToken || "";
    } catch (_error) {
      return memoryToken || "";
    }
  }

  function writeStoredToken(token) {
    memoryToken = String(token || "");
    try {
      window.localStorage.setItem(tokenStorageKey, memoryToken);
    } catch (_error) {
      // iOS can deny persistent storage in private or managed contexts.
    }
  }

  function clearStoredToken() {
    memoryToken = "";
    try {
      window.localStorage.removeItem(tokenStorageKey);
    } catch (_error) {
      // Keep the in-memory fallback cleared even when persistent storage is unavailable.
    }
  }

  function readPhoneSessionId() {
    try {
      const existing = window.sessionStorage.getItem(sessionStorageKey);
      if (existing) {
        return existing;
      }
      const generated = window.crypto && window.crypto.randomUUID
        ? window.crypto.randomUUID()
        : `session-${Date.now()}-${Math.random().toString(36).slice(2)}`;
      window.sessionStorage.setItem(sessionStorageKey, generated);
      return generated;
    } catch (_error) {
      return `session-${Date.now()}-${Math.random().toString(36).slice(2)}`;
    }
  }

  const state = {
    token: readStoredToken(),
    phoneSessionId: readPhoneSessionId(),
    phoneHeartbeatTimer: null,
    phoneHeartbeatInFlight: false,
    phoneHeartbeatLastError: "",
    phoneSession: null,
    activeThreadId: "",
    activeTurnId: "",
    busy: false,
    eventSource: null,
    liveMessages: new Map(),
    iphoneFiles: [],
    iphoneUploadDir: "",
    iphoneWorkspace: {
      source: "granted",
      selected: new Map(),
      search: "",
      inventoryKey: "",
      inventoryLoading: false,
      inventoryCache: new Map(),
      granted: null,
      appDocuments: null,
      artifacts: [],
      exports: [],
      renderedItems: []
    },
    nativeReadinessKey: "",
    nativeReadiness: null,
    nativeCommandPoller: null,
    nativeCommandPolling: false,
    nativeCommandLastError: "",
    nativeCommandPendingCount: 0,
    nativeCommandInFlight: null,
    nativeCommandTimeout: null
  };

  const el = {
    app: document.querySelector(".codex-app"),
    pairPanel: document.getElementById("pairPanel"),
    pairForm: document.getElementById("pairForm"),
    pairToken: document.getElementById("pairToken"),
    threadStage: document.getElementById("threadStage"),
    transcript: document.getElementById("transcript"),
    composer: document.getElementById("composer"),
    promptInput: document.getElementById("promptInput"),
    sendButton: document.getElementById("sendButton"),
    interruptButton: document.getElementById("interruptButton"),
    connectionStatus: document.getElementById("connectionStatus"),
    threadList: document.getElementById("threadList"),
    threadSearch: document.getElementById("threadSearch"),
    threadTitle: document.getElementById("threadTitle"),
    modelPill: document.getElementById("modelPill"),
    workspaceName: document.getElementById("workspaceName"),
    threadRail: document.getElementById("threadRail"),
    detailPane: document.getElementById("detailPane"),
    activityPane: document.getElementById("activityPane"),
    terminalPane: document.getElementById("terminalPane"),
    terminalEventList: document.getElementById("terminalEventList"),
    diffPane: document.getElementById("diffPane"),
    accessStatus: document.getElementById("accessStatus"),
    internetStatus: document.getElementById("internetStatus"),
    hostFilesStatus: document.getElementById("hostFilesStatus"),
    iphoneFilesStatus: document.getElementById("iphoneFilesStatus"),
    iphoneSessionStatus: document.getElementById("iphoneSessionStatus"),
    approvalStatus: document.getElementById("approvalStatus"),
    iphoneFileInput: document.getElementById("iphoneFileInput"),
    iphoneDirectoryInput: document.getElementById("iphoneDirectoryInput"),
    uploadFolderButton: document.getElementById("uploadFolderButton"),
    syncGrantedButton: document.getElementById("syncGrantedButton"),
    workspaceFolderButton: document.getElementById("workspaceFolderButton"),
    captureCameraButton: document.getElementById("captureCameraButton"),
    videoCaptureButton: document.getElementById("videoCaptureButton"),
    documentScanButton: document.getElementById("documentScanButton"),
    photoLibraryButton: document.getElementById("photoLibraryButton"),
    photoLibraryCatalogButton: document.getElementById("photoLibraryCatalogButton"),
    photoExportButton: document.getElementById("photoExportButton"),
    clipboardButton: document.getElementById("clipboardButton"),
    deviceProfileButton: document.getElementById("deviceProfileButton"),
    locationButton: document.getElementById("locationButton"),
    contactsButton: document.getElementById("contactsButton"),
    contactsAllButton: document.getElementById("contactsAllButton"),
    microphoneButton: document.getElementById("microphoneButton"),
    mediaLibraryButton: document.getElementById("mediaLibraryButton"),
    bluetoothScanButton: document.getElementById("bluetoothScanButton"),
    localNetworkScanButton: document.getElementById("localNetworkScanButton"),
    sensorsButton: document.getElementById("sensorsButton"),
    calendarButton: document.getElementById("calendarButton"),
    remindersButton: document.getElementById("remindersButton"),
    torchButton: document.getElementById("torchButton"),
    brightnessButton: document.getElementById("brightnessButton"),
    keepAwakeButton: document.getElementById("keepAwakeButton"),
    fileBridgePanel: document.getElementById("fileBridgePanel"),
    iphoneUploadRoot: document.getElementById("iphoneUploadRoot"),
    iphoneRuntimeState: document.getElementById("iphoneRuntimeState"),
    iphoneWorkspaceTabs: document.getElementById("iphoneWorkspaceTabs"),
    iphoneWorkspaceSearch: document.getElementById("iphoneWorkspaceSearch"),
    iphoneWorkspaceSelection: document.getElementById("iphoneWorkspaceSelection"),
    iphoneContextChips: document.getElementById("iphoneContextChips"),
    iphonePulseSource: document.getElementById("iphonePulseSource"),
    iphonePulseVisible: document.getElementById("iphonePulseVisible"),
    iphonePulseSelected: document.getElementById("iphonePulseSelected"),
    iphonePulseQueued: document.getElementById("iphonePulseQueued"),
    iphonePulseNative: document.getElementById("iphonePulseNative"),
    iphonePreviewTitle: document.getElementById("iphonePreviewTitle"),
    iphonePreviewBody: document.getElementById("iphonePreviewBody"),
    iphoneFileList: document.getElementById("iphoneFileList"),
    commandBridgePanel: document.getElementById("commandBridgePanel"),
    iphoneCommandSelect: document.getElementById("iphoneCommandSelect"),
    iphoneCommandText: document.getElementById("iphoneCommandText"),
    iphoneCommandStatus: document.getElementById("iphoneCommandStatus"),
    iphoneCommandPending: document.getElementById("iphoneCommandPending"),
    iphoneCommandHistory: document.getElementById("iphoneCommandHistory"),
    hostFsStatus: document.getElementById("hostFsStatus"),
    hostFsPath: document.getElementById("hostFsPath"),
    hostFsTarget: document.getElementById("hostFsTarget"),
    hostFsContent: document.getElementById("hostFsContent"),
    hostFsList: document.getElementById("hostFsList"),
    hostFsPreview: document.getElementById("hostFsPreview"),
    hostShellStatus: document.getElementById("hostShellStatus"),
    hostShellCwd: document.getElementById("hostShellCwd"),
    hostShellCommand: document.getElementById("hostShellCommand"),
    hostShellOutput: document.getElementById("hostShellOutput"),
    iphoneOpsStatus: document.getElementById("iphoneOpsStatus"),
    iphoneOpsDevice: document.getElementById("iphoneOpsDevice"),
    iphoneOpsBundle: document.getElementById("iphoneOpsBundle"),
    iphoneOpsTeam: document.getElementById("iphoneOpsTeam"),
    iphoneOpsOutput: document.getElementById("iphoneOpsOutput")
  };

  function authRequired() {
    return Boolean(config.pairing && config.pairing.required);
  }

  function currentUploadToken() {
    return authRequired() ? (state.token || readStoredToken()) : "";
  }

  function updateViewportMetrics() {
    const viewport = window.visualViewport;
    const viewportHeight = viewport && viewport.height ? viewport.height : window.innerHeight;
    if (viewportHeight) {
      document.documentElement.style.setProperty("--app-height", `${Math.round(viewportHeight)}px`);
    }
    const keyboardInset = viewport
      ? Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop)
      : 0;
    document.documentElement.style.setProperty("--keyboard-inset", `${Math.round(keyboardInset)}px`);
  }

  function bindViewportEvents() {
    updateViewportMetrics();
    window.addEventListener("resize", updateViewportMetrics);
    window.addEventListener("orientationchange", () => window.setTimeout(updateViewportMetrics, 250));
    if (window.visualViewport) {
      window.visualViewport.addEventListener("resize", updateViewportMetrics);
      window.visualViewport.addEventListener("scroll", updateViewportMetrics);
    }
    window.addEventListener("focusin", () => window.setTimeout(updateViewportMetrics, 80));
    window.addEventListener("focusout", () => window.setTimeout(updateViewportMetrics, 180));
  }

  function registerServiceWorker() {
    if (!("serviceWorker" in window.navigator)) {
      return;
    }
    const secureContext = window.isSecureContext
      || window.location.hostname === "localhost"
      || window.location.hostname === "127.0.0.1"
      || window.location.hostname === "[::1]";
    if (!secureContext) {
      return;
    }
    window.addEventListener("load", () => {
      window.navigator.serviceWorker.register("/service-worker.js").catch(() => {});
    });
  }

  function setStatus(text, tone) {
    el.connectionStatus.textContent = text;
    el.connectionStatus.dataset.tone = tone || "neutral";
  }

  function setBusy(busy) {
    state.busy = busy;
    el.sendButton.disabled = busy;
    el.interruptButton.disabled = !busy || !state.activeThreadId;
  }

  function showPaired(paired) {
    if (el.pairPanel) {
      el.pairPanel.hidden = paired || !authRequired();
    }
    if (el.threadStage) {
      el.threadStage.hidden = !paired;
    }
    if (el.composer) {
      el.composer.hidden = !paired;
    }
    if (el.app && paired) {
      el.app.classList.add("is-paired");
    } else if (el.app) {
      el.app.classList.remove("is-paired");
    }
  }

  async function api(path, options = {}) {
    const headers = Object.assign({}, options.headers || {});
    if (options.body && !headers["Content-Type"]) {
      headers["Content-Type"] = "application/json";
    }
    const token = currentUploadToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
    const response = await fetch(path, {
      method: options.method || "GET",
      headers,
      body: options.body ? JSON.stringify(options.body) : undefined
    });
    let payload = {};
    try {
      payload = await response.json();
    } catch (_error) {
      payload = {};
    }
    if (response.status === 401) {
      if (authRequired()) {
        showPaired(false);
        setStatus("Pairing required", "warn");
      } else {
        setStatus("Access denied", "bad");
      }
    }
    if (!response.ok) {
      const message = payload.error || `Request failed: ${response.status}`;
      throw new Error(message);
    }
    return payload;
  }

  function hostFsPath() {
    return (el.hostFsPath && el.hostFsPath.value ? el.hostFsPath.value : config.defaultCwd || "/").trim();
  }

  function hostShellCwd() {
    return (el.hostShellCwd && el.hostShellCwd.value ? el.hostShellCwd.value : config.defaultCwd || "/").trim();
  }

  function setHostShellStatus(text) {
    if (el.hostShellStatus) {
      el.hostShellStatus.textContent = text;
    }
  }

  function renderHostShellResult(result) {
    if (!el.hostShellOutput) {
      return;
    }
    const lines = [
      `$ ${result.command || ""}`,
      `cwd: ${result.cwd || ""}`,
      `exit: ${result.exit_code}  duration: ${result.duration_ms || 0} ms${result.timed_out ? "  timed out" : ""}`,
      "",
      result.stdout ? `stdout:\n${result.stdout}` : "stdout:",
      "",
      result.stderr ? `stderr:\n${result.stderr}` : "stderr:"
    ];
    el.hostShellOutput.textContent = lines.join("\n");
  }

  async function runHostShell() {
    const command = (el.hostShellCommand && el.hostShellCommand.value ? el.hostShellCommand.value : "").trim();
    if (!command) {
      throw new Error("Shell command is required.");
    }
    const cwd = hostShellCwd();
    setHostShellStatus("Running");
    const result = await api("/api/host/shell", {
      method: "POST",
      body: {
        command,
        cwd,
        timeout_seconds: 120
      }
    });
    if (el.hostShellCwd && result.cwd) {
      el.hostShellCwd.value = result.cwd;
    }
    renderHostShellResult(result);
    setHostShellStatus(result.ok ? "Exit 0" : `Exit ${result.exit_code}`);
    appendPaneLine(el.terminalEventList || el.terminalPane, "host/shell", {
      command: result.command,
      cwd: result.cwd,
      exit_code: result.exit_code,
      timed_out: result.timed_out,
      stdout: result.stdout,
      stderr: result.stderr
    });
    return result;
  }

  function clearHostShell() {
    if (el.hostShellCommand) {
      el.hostShellCommand.value = "";
    }
    if (el.hostShellOutput) {
      el.hostShellOutput.textContent = "";
    }
    setHostShellStatus("Ready");
  }

  function setIphoneOpsStatus(text) {
    if (el.iphoneOpsStatus) {
      el.iphoneOpsStatus.textContent = text;
    }
  }

  function iphoneOpsPayload() {
    const body = {};
    const device = (el.iphoneOpsDevice && el.iphoneOpsDevice.value ? el.iphoneOpsDevice.value : "").trim();
    const bundle = (el.iphoneOpsBundle && el.iphoneOpsBundle.value ? el.iphoneOpsBundle.value : "").trim();
    const team = (el.iphoneOpsTeam && el.iphoneOpsTeam.value ? el.iphoneOpsTeam.value : "").trim();
    if (device) {
      body.device = device;
    }
    if (bundle) {
      body.bundle_id = bundle;
    }
    if (team) {
      body.team = team;
    }
    return body;
  }

  function fillIphoneOpsDefaults(payload) {
    const defaults = payload.defaults || {};
    const savedConfig = payload.config || {};
    const device = defaults.device || {};
    if (el.iphoneOpsBundle && !el.iphoneOpsBundle.value && (defaults.bundle_id || savedConfig.bundle_id)) {
      el.iphoneOpsBundle.value = defaults.bundle_id || savedConfig.bundle_id;
    }
    if (el.iphoneOpsDevice && !el.iphoneOpsDevice.value && (savedConfig.device || device.name || device.udid)) {
      el.iphoneOpsDevice.value = savedConfig.device || device.name || device.udid;
    }
    if (el.iphoneOpsTeam && !el.iphoneOpsTeam.value && (defaults.team || savedConfig.team)) {
      el.iphoneOpsTeam.value = defaults.team || savedConfig.team;
    }
  }

  function renderIphoneOps(payload) {
    if (!el.iphoneOpsOutput) {
      return;
    }
    fillIphoneOpsDefaults(payload || {});
    const readiness = payload.readiness || payload.report || {};
    const command = payload.command || {};
    const ready = payload.ready !== undefined ? payload.ready : readiness.ready;
    const exit = command.exit_code;
    if (exit !== undefined) {
      setIphoneOpsStatus(payload.ok ? `Exit ${exit}` : `Exit ${exit}`);
    } else if (ready !== undefined) {
      setIphoneOpsStatus(ready ? "Wrapper ready" : "Needs setup");
    } else {
      setIphoneOpsStatus(payload.ok ? "Ready" : "Failed");
    }
    el.iphoneOpsOutput.textContent = JSON.stringify(payload || {}, null, 2);
  }

  async function loadIphoneOps() {
    setIphoneOpsStatus("Checking");
    const payload = await api("/api/iphone/ops");
    renderIphoneOps(payload);
    appendPaneLine(el.activityPane, "iphone/ops/status", {
      ready: Boolean(payload.readiness && payload.readiness.ready),
      device: payload.defaults && payload.defaults.device,
      bundle_id: payload.defaults && payload.defaults.bundle_id,
      source_root: payload.source_root
    });
    return payload;
  }

  async function runIphoneOps(path, label) {
    setIphoneOpsStatus(label);
    const payload = await api(path, {
      method: "POST",
      body: iphoneOpsPayload()
    });
    renderIphoneOps(payload);
    appendPaneLine(el.activityPane, label, {
      ok: Boolean(payload.ok),
      ready: payload.ready,
      exit_code: payload.command && payload.command.exit_code,
      stderr: payload.command && payload.command.stderr,
      observations: payload.observations,
      watch: payload.watch,
      device: payload.device,
      bundle_id: payload.bundle_id
    });
    return payload;
  }

  function hostFsTargetPath() {
    return (el.hostFsTarget && el.hostFsTarget.value ? el.hostFsTarget.value : "").trim();
  }

  function setHostFsStatus(text) {
    if (el.hostFsStatus) {
      el.hostFsStatus.textContent = text;
    }
  }

  function renderHostFs(payload) {
    if (!el.hostFsList || !el.hostFsPreview) {
      return;
    }
    const target = payload.target || {};
    const children = Array.isArray(payload.children) ? payload.children : [];
    setHostFsStatus(target.path || "Ready");
    el.hostFsList.replaceChildren();
    if (children.length) {
      children.forEach((child) => {
        const row = document.createElement("div");
        row.className = "host-fs-row";
        const open = document.createElement("button");
        open.type = "button";
        open.className = "secondary small";
        const title = document.createElement("strong");
        title.textContent = `${child.is_directory ? "dir" : "file"} ${child.name || child.path}`;
        const meta = document.createElement("small");
        meta.textContent = `${child.size || ""} ${child.modified || ""}`.trim();
        open.append(title, meta);
        open.addEventListener("click", () => {
          el.hostFsPath.value = child.path || "";
          if (child.is_directory) {
            loadHostFs(child.path).catch((error) => hostFsError("host/files/list-error", error));
          } else {
            readHostFs(child.path).catch((error) => hostFsError("host/files/read-error", error));
          }
        });
        const download = document.createElement("button");
        download.type = "button";
        download.className = "secondary small";
        download.textContent = "Get";
        download.addEventListener("click", () => downloadHostFs(child.path).catch((error) => hostFsError("host/files/download-error", error)));
        row.append(open, download);
        el.hostFsList.appendChild(row);
      });
    } else if (target.path) {
      const empty = document.createElement("p");
      empty.className = "empty-state";
      empty.textContent = target.is_directory ? "Directory is empty." : "No directory rows.";
      el.hostFsList.appendChild(empty);
    }
    if (payload.preview) {
      el.hostFsPreview.textContent = payload.preview.text || "";
      if (el.hostFsContent && !payload.preview.binary_hint) {
        el.hostFsContent.value = payload.preview.text || "";
      }
    } else {
      el.hostFsPreview.textContent = summarize(target);
    }
  }

  function hostFsError(method, error) {
    setHostFsStatus("Host FS error");
    appendPaneLine(el.activityPane, method, { error: error.message });
  }

  async function loadHostFs(path) {
    const target = (path || hostFsPath()).trim();
    setHostFsStatus("Listing host path");
    const query = new URLSearchParams({ path: target });
    const payload = await api(`/api/host/files?${query.toString()}`);
    if (el.hostFsPath) {
      el.hostFsPath.value = (payload.target && payload.target.path) || target;
    }
    renderHostFs(payload);
    appendPaneLine(el.activityPane, "host/files/list", { path: payload.target && payload.target.path, child_count: payload.child_count || 0 });
    return payload;
  }

  async function readHostFs(path) {
    const target = (path || hostFsPath()).trim();
    setHostFsStatus("Reading host file");
    const query = new URLSearchParams({ path: target });
    const payload = await api(`/api/host/files/read?${query.toString()}`);
    if (el.hostFsPath) {
      el.hostFsPath.value = (payload.file && payload.file.path) || target;
    }
    renderHostFs({ target: payload.file || {}, preview: payload.preview || {} });
    appendPaneLine(el.activityPane, "host/files/read", { path: payload.file && payload.file.path, bytes_read: payload.preview && payload.preview.bytes_read });
    return payload;
  }

  async function writeHostFs(append) {
    const target = hostFsPath();
    const content = el.hostFsContent ? el.hostFsContent.value : "";
    if (!target) {
      throw new Error("Host file path is required.");
    }
    setHostFsStatus(append ? "Appending host file" : "Writing host file");
    const payload = await api("/api/host/files/write", {
      method: "POST",
      body: { path: target, content, append: Boolean(append), mkdirs: true }
    });
    renderHostFs({ target: payload.file || {} });
    appendPaneLine(el.activityPane, append ? "host/files/append" : "host/files/write", payload);
    return payload;
  }

  async function mkdirHostFs() {
    const target = hostFsTargetPath() || hostFsPath();
    if (!target) {
      throw new Error("Directory path is required.");
    }
    setHostFsStatus("Creating directory");
    const payload = await api("/api/host/files/mkdir", {
      method: "POST",
      body: { path: target, parents: true, exist_ok: true }
    });
    if (el.hostFsPath) {
      el.hostFsPath.value = payload.directory && payload.directory.path ? payload.directory.path : target;
    }
    renderHostFs({ target: payload.directory || {} });
    appendPaneLine(el.activityPane, "host/files/mkdir", payload);
    return payload;
  }

  async function copyOrMoveHostFs(move) {
    const source = hostFsPath();
    const target = hostFsTargetPath();
    if (!source || !target) {
      throw new Error("Source and target paths are required.");
    }
    setHostFsStatus(move ? "Moving host path" : "Copying host path");
    const endpoint = move ? "/api/host/files/rename" : "/api/host/files/copy";
    const payload = await api(endpoint, {
      method: "POST",
      body: { path: source, target, overwrite: true }
    });
    if (el.hostFsPath) {
      el.hostFsPath.value = payload.target && payload.target.path ? payload.target.path : target;
    }
    renderHostFs({ target: payload.target || {} });
    appendPaneLine(el.activityPane, move ? "host/files/move" : "host/files/copy", payload);
    return payload;
  }

  async function deleteHostFs() {
    const target = hostFsPath();
    if (!target) {
      throw new Error("Host path is required.");
    }
    if (!window.confirm(`Delete host path?\n${target}`)) {
      return null;
    }
    setHostFsStatus("Deleting host path");
    const payload = await api("/api/host/files/delete", {
      method: "POST",
      body: { path: target, recursive: true }
    });
    appendPaneLine(el.activityPane, "host/files/delete", payload);
    const parent = payload.deleted && payload.deleted[0] && payload.deleted[0].parent;
    if (parent && el.hostFsPath) {
      el.hostFsPath.value = parent;
      await loadHostFs(parent);
    }
    return payload;
  }

  async function downloadHostFs(path) {
    const target = (path || hostFsPath()).trim();
    if (!target) {
      throw new Error("Host path is required.");
    }
    setHostFsStatus("Preparing download");
    const query = new URLSearchParams({ path: target });
    const headers = {};
    const token = currentUploadToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
    const response = await fetch(`/api/host/files/download?${query.toString()}`, { headers });
    if (!response.ok) {
      let payload = {};
      try {
        payload = await response.json();
      } catch (_error) {
        payload = {};
      }
      throw new Error(payload.error || `Download failed: ${response.status}`);
    }
    const blob = await response.blob();
    const disposition = response.headers.get("Content-Disposition") || "";
    const match = disposition.match(/filename="?([^";]+)"?/i);
    const fallback = target.split("/").filter(Boolean).pop() || "host-download";
    const filename = match ? match[1] : fallback;
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement("a");
    anchor.href = url;
    anchor.download = filename;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 5000);
    setHostFsStatus(`Downloaded ${filename}`);
    appendPaneLine(el.activityPane, "host/files/download", { path: target, filename, bytes: blob.size });
    return { path: target, filename, bytes: blob.size };
  }

  async function pair(token) {
    const trimmed = String(token || "").trim();
    if (!trimmed && authRequired()) {
      throw new Error("Token is required.");
    }
    state.token = trimmed;
    const result = await api("/api/codex/pair", {
      method: "POST",
      body: { token: trimmed }
    });
    if (trimmed) {
      writeStoredToken(trimmed);
    } else {
      clearStoredToken();
    }
    syncNativeToken();
    showPaired(true);
    setStatus("Connected", "ok");
    return result;
  }

  function clearTokenFromLocation() {
    const current = new URL(window.location.href);
    if (!current.searchParams.has("token")) {
      return;
    }
    current.searchParams.delete("token");
    const cleanPath = `${current.pathname}${current.search}${current.hash}`;
    window.history.replaceState({}, document.title, cleanPath || "/");
  }

  function readShareResultFromLocation() {
    const current = new URL(window.location.href);
    const status = current.searchParams.get("share") || "";
    if (!status) {
      return null;
    }
    const result = {
      status,
      count: current.searchParams.get("count") || ""
    };
    current.searchParams.delete("share");
    current.searchParams.delete("count");
    const cleanPath = `${current.pathname}${current.search}${current.hash}`;
    window.history.replaceState({}, document.title, cleanPath || "/");
    return result;
  }

  function handleShareResult(result) {
    if (!result) {
      return;
    }
    appendPaneLine(el.activityPane, "iphone/share-target", result);
    if (result.status === "received") {
      el.iphoneFilesStatus.textContent = result.count ? `Shared ${result.count}` : "Shared";
      loadIphoneFiles().catch((error) => appendPaneLine(el.activityPane, "iphone/share-target/error", { error: error.message }));
      return;
    }
    if (result.status === "auth-required") {
      setStatus(authRequired() ? "Pair before sharing files" : "Share was not accepted", "warn");
    } else if (result.status === "empty") {
      el.iphoneFilesStatus.textContent = "No shared files";
    }
  }

  async function loadStatus() {
    const status = await api("/api/codex/status");
    const gateway = status.gateway || {};
    const mode = status.mode || {};
    el.workspaceName.textContent = mode.cwd || config.defaultCwd || "Codex";
    el.modelPill.textContent = gateway.initialize && gateway.initialize.userAgent
      ? "Host Codex"
      : "Host default";
    setStatus(gateway.initialized ? "Connected" : "Starting Codex", gateway.initialized ? "ok" : "warn");
    renderAccess(status.access || {});
    renderMcpSummary(gateway.mcp_statuses || {});
    renderApprovals(gateway.pending_approvals || []);
    return status;
  }

  async function loadAccess(probe) {
    const query = probe ? "?probe=1" : "";
    const access = await api(`/api/codex/access${query}`);
    renderAccess(access);
    return access;
  }

  function renderAccess(access) {
    if (!el.accessStatus) {
      return;
    }
    const mode = access.mode || {};
    const internet = access.internet || {};
    const probe = internet.probe || {};
    const files = access.files || {};
    const host = files.host || {};
    const iphone = files.iphone || {};
    const recentFiles = Array.isArray(iphone.recent) ? iphone.recent : [];
    const recent = recentFiles.length;
    state.iphoneFiles = recentFiles;
    state.iphoneUploadDir = iphone.upload_dir || state.iphoneUploadDir || "";

    el.accessStatus.textContent = access.enabled ? "iPhone workspace with Codex write-back" : "Restricted";
    el.internetStatus.textContent = probe.checked
      ? (probe.reachable ? `Online ${probe.latency_ms || 0} ms` : "Check failed")
      : (internet.enabled ? "Enabled" : "Off");
    el.hostFilesStatus.textContent = host.mode === "unrestricted" ? "Mac cwd available" : "Workspace only";
    el.iphoneFilesStatus.textContent = recent ? `${recent} file${recent === 1 ? "" : "s"}` : "Ready";
    el.approvalStatus.textContent = mode.approvalPolicy || "never";
    renderPhoneSessions(iphone.sessions || (iphone.commands && iphone.commands.sessions) || {});
    renderFileBridge(recentFiles, state.iphoneUploadDir);
    renderIphoneCommands(iphone.commands || {});
    renderNativeReadiness(iphone.native || {});
  }

  function renderPhoneSessions(sessionState) {
    if (!el.iphoneSessionStatus) {
      return;
    }
    const sessions = Array.isArray(sessionState.sessions) ? sessionState.sessions : [];
    const latest = sessionState.latest || sessions[0] || null;
    state.phoneSession = latest;
    const activeCount = Number(sessionState.active_count || 0);
    const nativeActiveCount = Number(sessionState.native_active_count || 0);
    renderWorkspaceRuntime();
    renderWorkspacePulse(state.iphoneWorkspace.renderedItems.length || 0);
    if (nativeActiveCount) {
      const nativeLatest = sessions.find((session) => session && session.active && session.native_bridge) || latest;
      if (nativeLatest && nativeLatest.auto_full_snapshot_queued_at) {
        el.iphoneSessionStatus.textContent = nativeActiveCount === 1 ? "Native armed" : `${nativeActiveCount} armed`;
        return;
      }
      el.iphoneSessionStatus.textContent = nativeActiveCount === 1 ? "Native live" : `${nativeActiveCount} native`;
      return;
    }
    if (activeCount) {
      el.iphoneSessionStatus.textContent = activeCount === 1 ? "Browser live" : `${activeCount} browsers`;
      return;
    }
    if (latest && latest.last_seen_at) {
      el.iphoneSessionStatus.textContent = `Stale ${latest.last_seen_at.split("T").pop() || latest.last_seen_at}`;
      return;
    }
    el.iphoneSessionStatus.textContent = "No heartbeat";
  }

  function renderNativeReadiness(native) {
    if (!native || !native.checked) {
      return;
    }
    state.nativeReadiness = native;
    renderWorkspaceRuntime();
    const devices = native.devices || {};
    const signing = native.signing || {};
    const pairedCount = Number(devices.paired_count || 0);
    const identityCount = Number(signing.development_identity_count || 0);
    const key = [
      native.ready ? "ready" : "not-ready",
      pairedCount,
      signing.development_team_configured ? "team" : "no-team",
      identityCount
    ].join(":");
    if (state.nativeReadinessKey === key) {
      return;
    }
    state.nativeReadinessKey = key;
    appendPaneLine(el.activityPane, "iphone/native-readiness", {
      ready: Boolean(native.ready),
      paired_devices: pairedCount,
      development_team_configured: Boolean(signing.development_team_configured),
      development_identity_count: identityCount,
      install_helper: native.install_helper || "scripts/install_iphone_wrapper.sh"
    });
  }

  function nativeFileBridge() {
    return window.webkit
      && window.webkit.messageHandlers
      && window.webkit.messageHandlers.codexFileBridge;
  }

  function syncNativeToken() {
    const bridge = nativeFileBridge();
    if (!bridge) {
      return false;
    }
    bridge.postMessage({
      action: "sync-token",
      token: currentUploadToken()
    });
    return true;
  }

  function isIOSRuntime() {
    return /iPad|iPhone|iPod/.test(window.navigator.userAgent)
      || (window.navigator.platform === "MacIntel" && window.navigator.maxTouchPoints > 1);
  }

  function supportsDirectoryInput() {
    return Boolean(el.iphoneDirectoryInput && "webkitdirectory" in el.iphoneDirectoryInput && !isIOSRuntime());
  }

  function updateFilePickerCapabilities() {
    const hasNativeBridge = Boolean(nativeFileBridge());
    const canPickFolders = hasNativeBridge || supportsDirectoryInput();
    [el.uploadFolderButton, el.workspaceFolderButton].forEach((button) => {
      if (!button) {
        return;
      }
      button.hidden = !canPickFolders;
      button.disabled = !canPickFolders;
      button.setAttribute("aria-hidden", canPickFolders ? "false" : "true");
    });
    if (el.syncGrantedButton) {
      el.syncGrantedButton.hidden = !hasNativeBridge;
      el.syncGrantedButton.disabled = !hasNativeBridge;
      el.syncGrantedButton.setAttribute("aria-hidden", hasNativeBridge ? "false" : "true");
    }
    [el.captureCameraButton, el.videoCaptureButton, el.documentScanButton, el.photoLibraryButton, el.photoLibraryCatalogButton, el.photoExportButton, el.clipboardButton, el.deviceProfileButton, el.locationButton, el.contactsButton, el.contactsAllButton, el.microphoneButton, el.mediaLibraryButton, el.bluetoothScanButton, el.localNetworkScanButton, el.sensorsButton, el.calendarButton, el.remindersButton, el.torchButton, el.brightnessButton, el.keepAwakeButton].forEach((button) => {
      if (!button) {
        return;
      }
      button.hidden = !hasNativeBridge;
      button.disabled = !hasNativeBridge;
      button.setAttribute("aria-hidden", hasNativeBridge ? "false" : "true");
    });
    if (el.app) {
      el.app.dataset.nativeFileBridge = hasNativeBridge ? "1" : "0";
      el.app.dataset.iosRuntime = isIOSRuntime() ? "1" : "0";
      el.app.dataset.standalone = (window.matchMedia("(display-mode: standalone)").matches || window.navigator.standalone) ? "1" : "0";
    }
    document.documentElement.dataset.nativeFileBridge = hasNativeBridge ? "1" : "0";
    document.documentElement.dataset.iosRuntime = isIOSRuntime() ? "1" : "0";
    document.documentElement.dataset.standalone = (window.matchMedia("(display-mode: standalone)").matches || window.navigator.standalone) ? "1" : "0";
    if (hasNativeBridge) {
      syncNativeToken();
      startNativeCommandPolling();
    } else {
      stopNativeCommandPolling();
    }
    sendPhoneHeartbeat();
    renderWorkspaceRuntime();
  }

  function phoneHeartbeatPayload() {
    const hasNativeBridge = Boolean(nativeFileBridge());
    const standalone = window.matchMedia("(display-mode: standalone)").matches || Boolean(window.navigator.standalone);
    return {
      session_id: state.phoneSessionId,
      client: hasNativeBridge ? "wkwebview" : "browser",
      native_bridge: hasNativeBridge,
      ios_runtime: isIOSRuntime(),
      standalone,
      visible: !document.hidden,
      command_poller: Boolean(state.nativeCommandPoller),
      command_in_flight: Boolean(state.nativeCommandInFlight),
      in_flight_surface: state.nativeCommandInFlight && state.nativeCommandInFlight.surface ? state.nativeCommandInFlight.surface : "",
      href: window.location.href,
      title: document.title,
      path: window.location.pathname,
      viewport: {
        width: Math.round(window.innerWidth || 0),
        height: Math.round(window.innerHeight || 0),
        visual_width: Math.round(window.visualViewport && window.visualViewport.width ? window.visualViewport.width : window.innerWidth || 0),
        visual_height: Math.round(window.visualViewport && window.visualViewport.height ? window.visualViewport.height : window.innerHeight || 0),
        device_pixel_ratio: Number(window.devicePixelRatio || 1)
      },
      screen: {
        width: window.screen ? Number(window.screen.width || 0) : 0,
        height: window.screen ? Number(window.screen.height || 0) : 0,
        orientation: window.screen && window.screen.orientation ? String(window.screen.orientation.type || "") : ""
      }
    };
  }

  async function sendPhoneHeartbeat() {
    if (state.phoneHeartbeatInFlight) {
      return null;
    }
    state.phoneHeartbeatInFlight = true;
    try {
      const payload = await api("/api/iphone/session", {
        method: "POST",
        body: phoneHeartbeatPayload()
      });
      state.phoneHeartbeatLastError = "";
      renderPhoneSessions(payload.sessions || {});
      return payload;
    } catch (error) {
      if (state.phoneHeartbeatLastError !== error.message) {
        state.phoneHeartbeatLastError = error.message;
        appendPaneLine(el.activityPane, "iphone/session/heartbeat-error", { error: error.message });
      }
      return null;
    } finally {
      state.phoneHeartbeatInFlight = false;
    }
  }

  function startPhoneHeartbeat() {
    if (state.phoneHeartbeatTimer) {
      return;
    }
    sendPhoneHeartbeat();
    state.phoneHeartbeatTimer = window.setInterval(sendPhoneHeartbeat, 5000);
  }

  const workspaceSourceLabels = {
    granted: "Granted Folders",
    "app-documents": "App Documents",
    uploads: "Uploads",
    exports: "Cached Copies",
    media: "Photos/Media",
    clipboard: "Clipboard"
  };

  const workspaceSourceShortLabels = {
    granted: "Granted",
    "app-documents": "App Docs",
    uploads: "Uploads",
    exports: "Cached",
    media: "Media",
    clipboard: "Clipboard"
  };

  function formatBytes(bytes) {
    const value = Number(bytes || 0);
    if (!Number.isFinite(value) || value <= 0) {
      return "";
    }
    const units = ["B", "KB", "MB", "GB"];
    let size = value;
    let unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit += 1;
    }
    return `${size >= 10 || unit === 0 ? Math.round(size) : size.toFixed(1)} ${units[unit]}`;
  }

  function encodeIphoneRelativePath(path) {
    return String(path || "")
      .split("/")
      .map((part) => encodeURIComponent(part))
      .join("/");
  }

  function fileSource(file) {
    return String(file && file.source ? file.source : "").toLowerCase();
  }

  function fileSourceLabel(file) {
    const source = fileSource(file).replace(/^native-wkwebview-/, "");
    if (!source) {
      return "upload";
    }
    return source.replace(/-/g, " ");
  }

  function artifactControl(payload, file) {
    return String(
      (payload && payload.control)
        || (file && file.source ? String(file.source).replace(/^native-wkwebview-/, "") : "")
        || ""
    ).toLowerCase();
  }

  function isJsonFile(file) {
    const name = String(file && file.name ? file.name : "").toLowerCase();
    const mime = String(file && file.mime_type ? file.mime_type : "").toLowerCase();
    return name.endsWith(".json") || mime.includes("json");
  }

  function isInventorySource(file) {
    const source = fileSource(file);
    return source.includes("granted-files-list") || source.includes("app-documents-list");
  }

  function isControlArtifact(file) {
    const source = fileSource(file);
    return source.startsWith("native-wkwebview-")
      && (source.includes("-list")
        || source.includes("-delete")
        || source.includes("-mkdir")
        || source.includes("-move")
        || source.includes("-write")
        || source.includes("-append")
        || source.includes("-clear")
        || source.includes("-resync")
        || source.includes("device-profile")
        || source.includes("sensors")
        || source.includes("location")
        || source.includes("contacts")
        || source.includes("calendar")
        || source.includes("reminders"));
  }

  function workspaceItemKey(item) {
    return [
      item.source || "item",
      item.selectionId || "",
      item.operationPath || item.uploadRelativePath || item.relativePath || item.path || item.name || ""
    ].join(":");
  }

  function selectedWorkspaceItems() {
    return Array.from(state.iphoneWorkspace.selected.values());
  }

  function setWorkspaceStatus(text) {
    if (el.iphoneUploadRoot) {
      el.iphoneUploadRoot.textContent = text;
    }
  }

  function setWorkspacePreview(title, text) {
    if (el.iphonePreviewTitle) {
      el.iphonePreviewTitle.textContent = title || "Preview";
    }
    if (el.iphonePreviewBody) {
      el.iphonePreviewBody.textContent = text || "";
    }
    const panel = el.iphonePreviewBody ? el.iphonePreviewBody.closest(".iphone-preview-panel") : null;
    if (panel) {
      const hasPreview = Boolean((title && title !== "No file selected") || (text && !String(text).startsWith("Select a received file")));
      panel.classList.toggle("has-preview", hasPreview);
    }
  }

  function renderWorkspaceRuntime() {
    if (!el.iphoneRuntimeState) {
      return;
    }
    const latest = state.phoneSession || {};
    const nativeLive = Boolean(latest.native_bridge && latest.active);
    const browserLive = Boolean(latest.active && !latest.native_bridge);
    if (nativeFileBridge()) {
      el.iphoneRuntimeState.textContent = "Native live. Grants and write-back are available.";
      return;
    }
    const readiness = state.nativeReadiness || {};
    if (readiness.checked && !readiness.ready) {
      const signing = readiness.signing || {};
      const devices = readiness.devices || {};
      const missing = [];
      if (!Number(devices.paired_count || 0)) {
        missing.push("pair/install");
      }
      if (!signing.development_team_configured) {
        missing.push("signing");
      }
      el.iphoneRuntimeState.textContent = `Browser preview. Native not ready${missing.length ? `: ${missing.join(", ")}` : ""}.`;
      return;
    }
    if (browserLive) {
      el.iphoneRuntimeState.textContent = "Browser preview. Native wrapper not foregrounded.";
      return;
    }
    if (nativeLive) {
      el.iphoneRuntimeState.textContent = "Native live elsewhere. This tab is browser preview.";
      return;
    }
    el.iphoneRuntimeState.textContent = "Browser preview. Install/signing or wrapper is missing.";
  }

  function grantStatus(selection) {
    const bookmark = selection && selection.bookmark ? selection.bookmark : {};
    const cached = selection && selection.cached ? selection.cached : {};
    if (selection && selection.has_active_grant) {
      return { label: "active picker grant", tone: "ok", writable: true };
    }
    if (bookmark && bookmark.available && bookmark.stale) {
      return { label: "stale bookmark", tone: "warn", writable: true };
    }
    if (bookmark && bookmark.available) {
      return { label: "bookmark", tone: "ok", writable: true };
    }
    if (cached && cached.available) {
      return { label: "cached fallback", tone: "warn", writable: false };
    }
    return { label: "unavailable", tone: "bad", writable: false };
  }

  function grantBackingRecord(selection) {
    if (selection && selection.active_grant && selection.active_grant.available) {
      return selection.active_grant;
    }
    if (selection && selection.bookmark && selection.bookmark.available) {
      return selection.bookmark;
    }
    if (selection && selection.cached && selection.cached.available) {
      return selection.cached;
    }
    return selection && (selection.active_grant || selection.bookmark || selection.cached) || {};
  }

  function grantOperationPath(relativePath, rootName) {
    const path = String(relativePath || "").replace(/\\/g, "/");
    const root = String(rootName || "").replace(/\\/g, "/");
    if (root && path === root) {
      return "";
    }
    if (root && path.startsWith(`${root}/`)) {
      return path.slice(root.length + 1);
    }
    return path;
  }

  function uploadItemFromFile(file, source = "uploads") {
    return {
      source,
      sourceLabel: workspaceSourceLabels[source] || fileSourceLabel(file),
      name: file.name || file.relative_path || "iPhone file",
      displayPath: file.relative_path || file.path || file.name || "",
      uploadRelativePath: file.relative_path || "",
      hostPath: file.path || "",
      relativePath: file.relative_path || "",
      path: file.path || "",
      mimeType: file.mime_type || "",
      size: file.size || formatBytes(file.size_bytes),
      bytes: file.size_bytes || 0,
      modified: file.modified || file.received_at || "",
      status: fileSourceLabel(file),
      statusTone: "ok",
      writable: true,
      readable: true,
      file
    };
  }

  function buildUploadItems(files) {
    return (Array.isArray(files) ? files : [])
      .filter((file) => !isControlArtifact(file))
      .filter((file) => {
        const source = fileSource(file);
        return !source.includes("photos")
          && !source.includes("photo")
          && !source.includes("camera")
          && !source.includes("video")
          && !source.includes("media")
          && !source.includes("clipboard")
          && !source.includes("app-documents-export")
          && !source.includes("granted-files-export");
      })
      .map((file) => uploadItemFromFile(file, "uploads"));
  }

  function buildFileSourceItems(files, sourceName, matcher) {
    return (Array.isArray(files) ? files : [])
      .filter((file) => matcher(fileSource(file), file))
      .map((file) => uploadItemFromFile(file, sourceName));
  }

  function buildGrantedItems() {
    const inventory = state.iphoneWorkspace.granted || {};
    const selections = Array.isArray(inventory.selections) ? inventory.selections : [];
    const items = [];
    selections.forEach((selection) => {
      const status = grantStatus(selection);
      const backing = grantBackingRecord(selection);
      const rootName = selection.display_name || backing.name || "Granted folder";
      items.push({
        source: "granted",
        sourceLabel: "Granted Folders",
        name: rootName,
        displayPath: backing.path || selection.original_path || rootName,
        selectionId: selection.id || "",
        operationPath: "",
        relativePath: rootName,
        isDirectory: true,
        bytes: backing.bytes || 0,
        size: formatBytes(backing.bytes),
        modified: backing.modified_at || selection.cached_at || "",
        mimeType: backing.mime_type || "",
        status: status.label,
        statusTone: status.tone,
        writable: status.writable,
        readable: Boolean(backing.available),
        root: true
      });
      const entries = Array.isArray(backing.entries) ? backing.entries : [];
      entries.forEach((entry) => {
        const operationPath = grantOperationPath(entry.relative_path, rootName);
        items.push({
          source: "granted",
          sourceLabel: "Granted Folders",
          name: entry.name || operationPath || "Granted item",
          displayPath: entry.relative_path || operationPath,
          selectionId: selection.id || "",
          operationPath,
          relativePath: entry.relative_path || operationPath,
          isDirectory: Boolean(entry.is_directory),
          bytes: entry.bytes || 0,
          size: formatBytes(entry.bytes),
          modified: entry.modified_at || "",
          mimeType: entry.mime_type || "",
          status: status.label,
          statusTone: status.tone,
          writable: status.writable,
          readable: Boolean(backing.available)
        });
      });
    });
    return items;
  }

  function buildAppDocumentItems() {
    const inventory = state.iphoneWorkspace.appDocuments || {};
    const records = Array.isArray(inventory.records) ? inventory.records : [];
    return records.map((record) => ({
      source: "app-documents",
      sourceLabel: "App Documents",
      name: record.name || record.relative_path || "App document",
      displayPath: record.relative_path || record.path || record.name || "",
      operationPath: record.relative_path || "",
      relativePath: record.relative_path || "",
      isDirectory: Boolean(record.is_directory),
      bytes: record.bytes || 0,
      size: formatBytes(record.bytes),
      modified: record.modified_at || "",
      mimeType: record.mime_type || "",
      status: "app document",
      statusTone: "ok",
      writable: true,
      readable: true
    }));
  }

  function buildExportItems(files) {
    const staged = (state.iphoneWorkspace.exports || []).map((record) => ({
      source: "exports",
      sourceLabel: "Cached Copies",
      name: record.name || "Staged export",
      displayPath: record.source_path || record.download_path || record.path || "",
      hostPath: record.path || "",
      path: record.path || "",
      mimeType: record.mime_type || "",
      size: record.size || formatBytes(record.size_bytes),
      bytes: record.size_bytes || 0,
      modified: record.created_at || "",
      status: record.archived ? "staged folder zip" : "staged export",
      statusTone: "ok",
      writable: true,
      readable: Boolean(record.path)
    }));
    const received = buildFileSourceItems(files, "exports", (source) => (
      source.includes("app-documents-export")
      || source.includes("granted-files-export")
      || source.includes("cache-resync")
    ));
    return [...received, ...staged];
  }

  function workspaceItems(files = state.iphoneFiles) {
    if (state.iphoneWorkspace.source === "granted") {
      return buildGrantedItems();
    }
    if (state.iphoneWorkspace.source === "app-documents") {
      return buildAppDocumentItems();
    }
    if (state.iphoneWorkspace.source === "exports") {
      return buildExportItems(files);
    }
    if (state.iphoneWorkspace.source === "media") {
      return buildFileSourceItems(files, "media", (source) => (
        source.includes("photos")
        || source.includes("photo")
        || source.includes("camera")
        || source.includes("video")
        || source.includes("media")
        || source.includes("document-scan")
        || source.includes("microphone")
      ));
    }
    if (state.iphoneWorkspace.source === "clipboard") {
      return buildFileSourceItems(files, "clipboard", (source) => source.includes("clipboard"));
    }
    return buildUploadItems(files);
  }

  function workspaceSourceCounts(files = state.iphoneFiles) {
    const previousSource = state.iphoneWorkspace.source;
    const counts = {};
    Object.keys(workspaceSourceLabels).forEach((source) => {
      state.iphoneWorkspace.source = source;
      counts[source] = workspaceItems(files).length;
    });
    state.iphoneWorkspace.source = previousSource;
    return counts;
  }

  function renderWorkspaceSourceCounts(files = state.iphoneFiles) {
    const counts = workspaceSourceCounts(files);
    Object.entries(counts).forEach(([source, count]) => {
      document.querySelectorAll(`[data-source-count="${source}"]`).forEach((node) => {
        node.textContent = String(count);
      });
    });
    return counts;
  }

  function renderWorkspacePulse(visibleCount = 0) {
    const selectedCount = selectedWorkspaceItems().length;
    if (el.iphonePulseSource) {
      el.iphonePulseSource.textContent = workspaceSourceShortLabels[state.iphoneWorkspace.source] || state.iphoneWorkspace.source;
    }
    if (el.iphonePulseVisible) {
      el.iphonePulseVisible.textContent = String(visibleCount);
    }
    if (el.iphonePulseSelected) {
      el.iphonePulseSelected.textContent = String(selectedCount);
    }
    if (el.iphonePulseQueued) {
      el.iphonePulseQueued.textContent = String(state.nativeCommandPendingCount || 0);
    }
    if (el.iphonePulseNative) {
      const latest = state.phoneSession || {};
      el.iphonePulseNative.textContent = nativeFileBridge()
        ? "Live"
        : (latest && latest.native_bridge && latest.active ? "Elsewhere" : "Browser");
    }
  }

  function filteredWorkspaceItems(files = state.iphoneFiles) {
    const query = state.iphoneWorkspace.search.trim().toLowerCase();
    const rows = workspaceItems(files);
    if (!query) {
      return rows;
    }
    return rows.filter((item) => [
      item.name,
      item.displayPath,
      item.hostPath,
      item.mimeType,
      item.status,
      item.sourceLabel
    ].some((value) => String(value || "").toLowerCase().includes(query)));
  }

  function workspaceItemLine(item) {
    const details = [
      `${item.sourceLabel || item.source}: ${item.displayPath || item.name}`,
      item.hostPath ? `host_path=${item.hostPath}` : "",
      item.selectionId ? `selection_id=${item.selectionId}` : "",
      item.operationPath ? `phone_path=${item.operationPath}` : "",
      item.size ? `size=${item.size}` : "",
      item.mimeType ? `type=${item.mimeType}` : "",
      item.status ? `status=${item.status}` : ""
    ].filter(Boolean);
    return `- ${details.join(" | ")}`;
  }

  function renderWorkspaceContext() {
    const selected = selectedWorkspaceItems();
    if (el.iphoneWorkspaceSelection) {
      el.iphoneWorkspaceSelection.textContent = `${selected.length} selected`;
    }
    renderWorkspacePulse(state.iphoneWorkspace.renderedItems.length || 0);
    if (!el.iphoneContextChips) {
      return;
    }
    el.iphoneContextChips.replaceChildren();
    const visible = selected.slice(0, 8);
    visible.forEach((item) => {
      const chip = document.createElement("span");
      chip.className = "iphone-context-chip";
      const label = document.createElement("span");
      label.textContent = item.name || item.displayPath || "iPhone item";
      chip.appendChild(label);
      el.iphoneContextChips.appendChild(chip);
    });
    if (selected.length > visible.length) {
      const more = document.createElement("span");
      more.className = "iphone-context-chip";
      const label = document.createElement("span");
      label.textContent = `+${selected.length - visible.length} more`;
      more.appendChild(label);
      el.iphoneContextChips.appendChild(more);
    }
  }

  function emptyWorkspaceText() {
    if (state.iphoneWorkspace.inventoryLoading) {
      return "Indexing phone workspace artifacts.";
    }
    if (state.iphoneWorkspace.source === "granted") {
      return nativeFileBridge()
        ? "No granted folder inventory yet. Refresh the live grant to list remembered iOS folders."
        : "No granted folder inventory yet. Browser preview can queue a refresh, but the native wrapper must foreground before grants are available.";
    }
    if (state.iphoneWorkspace.source === "app-documents") {
      return "No app document inventory yet. Refresh app documents from the native wrapper.";
    }
    if (state.iphoneWorkspace.source === "uploads") {
      return "No received iPhone uploads yet.";
    }
    return "No files are indexed for this source yet.";
  }

  function renderWorkspaceRows(files = state.iphoneFiles) {
    if (!el.iphoneFileList) {
      return;
    }
    const rows = filteredWorkspaceItems(files);
    state.iphoneWorkspace.renderedItems = rows;
    renderWorkspaceSourceCounts(files);
    renderWorkspacePulse(rows.length);
    el.iphoneFileList.replaceChildren();
    if (!rows.length) {
      const empty = document.createElement("p");
      empty.className = "empty-state";
      empty.textContent = emptyWorkspaceText();
      el.iphoneFileList.appendChild(empty);
      return;
    }
    rows.slice(0, 200).forEach((item) => {
      const key = workspaceItemKey(item);
      const row = document.createElement("article");
      row.className = `file-row${state.iphoneWorkspace.selected.has(key) ? " is-selected" : ""}`;

      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.className = "file-select";
      checkbox.checked = state.iphoneWorkspace.selected.has(key);
      checkbox.setAttribute("aria-label", `Select ${item.name || "iPhone file"}`);
      checkbox.addEventListener("change", () => {
        if (checkbox.checked) {
          state.iphoneWorkspace.selected.set(key, item);
        } else {
          state.iphoneWorkspace.selected.delete(key);
        }
        renderWorkspaceContext();
        renderWorkspaceRows(files);
      });

      const body = document.createElement("div");
      const name = document.createElement("strong");
      name.textContent = item.name || item.displayPath || "iPhone item";
      const path = document.createElement("span");
      path.textContent = item.displayPath || item.hostPath || item.operationPath || "";
      const meta = document.createElement("small");
      meta.textContent = [
        item.sourceLabel,
        item.isDirectory ? "folder" : "file",
        item.size,
        item.mimeType,
        item.modified
      ].filter(Boolean).join(" - ");
      const badges = document.createElement("div");
      badges.className = "file-badges";
      [
        { text: item.status, tone: item.statusTone },
        item.writable === false ? { text: "read-only", tone: "warn" } : null,
        item.selectionId ? { text: "grant", tone: "ok" } : null
      ].filter(Boolean).forEach((badge) => {
        const badgeEl = document.createElement("span");
        badgeEl.className = `file-badge ${badge.tone || ""}`.trim();
        badgeEl.textContent = badge.text;
        badges.appendChild(badgeEl);
      });
      body.append(name, path, meta, badges);

      const actions = document.createElement("div");
      actions.className = "file-row-actions";
      const preview = document.createElement("button");
      preview.type = "button";
      preview.className = "secondary small";
      preview.textContent = item.uploadRelativePath ? "Preview" : "Export";
      preview.addEventListener("click", () => {
        if (item.uploadRelativePath) {
          previewWorkspaceItem(item).catch((error) => setWorkspacePreview(item.name, error.message));
        } else {
          exportWorkspaceItems([item]).catch((error) => {
            setWorkspacePreview(item.name, error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/export-error", { error: error.message });
          });
        }
      });
      const open = document.createElement("button");
      open.type = "button";
      open.className = "secondary small";
      open.textContent = "Open";
      open.addEventListener("click", () => {
        if (item.hostPath || item.uploadRelativePath) {
          revealIphoneUploads(item.hostPath || item.uploadRelativePath).catch((error) => appendPaneLine(el.activityPane, "iphone/files/reveal-error", { error: error.message }));
        } else {
          exportWorkspaceItems([item]).catch((error) => appendPaneLine(el.activityPane, "iphone/workspace/export-error", { error: error.message }));
        }
      });
      actions.append(preview, open);
      row.append(checkbox, body, actions);
      el.iphoneFileList.appendChild(row);
    });
  }

  function renderFileBridge(files, uploadDir) {
    if (!el.fileBridgePanel || !el.iphoneFileList) {
      return;
    }
    const rows = Array.isArray(files) ? files : [];
    const grantedCount = state.iphoneWorkspace.granted && Array.isArray(state.iphoneWorkspace.granted.selections)
      ? state.iphoneWorkspace.granted.selections.length
      : 0;
    const appDocCount = state.iphoneWorkspace.appDocuments && Array.isArray(state.iphoneWorkspace.appDocuments.records)
      ? state.iphoneWorkspace.appDocuments.records.length
      : 0;
    const sourceLabel = workspaceSourceLabels[state.iphoneWorkspace.source] || "iPhone Files";
    setWorkspaceStatus(`${sourceLabel} - ${grantedCount} grants, ${appDocCount} app docs, ${rows.length} received files`);
    renderWorkspaceRuntime();
    renderWorkspaceContext();
    renderWorkspaceRows(rows);
    refreshWorkspaceIndexes(rows);
  }

  async function loadIphoneArtifact(file) {
    if (!file || !file.relative_path || !isJsonFile(file)) {
      return null;
    }
    const cacheKey = `${file.relative_path}:${file.modified || ""}:${file.size_bytes || ""}`;
    if (state.iphoneWorkspace.inventoryCache.has(cacheKey)) {
      return state.iphoneWorkspace.inventoryCache.get(cacheKey);
    }
    const payload = await api(`/api/iphone/files/${encodeIphoneRelativePath(file.relative_path)}`);
    const text = payload && payload.preview && payload.preview.text ? payload.preview.text : "";
    if (!text.trim()) {
      return null;
    }
    const parsed = JSON.parse(text);
    const artifact = { file, payload: parsed, control: artifactControl(parsed, file) };
    state.iphoneWorkspace.inventoryCache.set(cacheKey, artifact);
    return artifact;
  }

  async function refreshWorkspaceIndexes(files) {
    const rows = Array.isArray(files) ? files : [];
    const key = rows.map((file) => `${file.relative_path || ""}:${file.modified || ""}:${file.size_bytes || ""}`).join("|");
    if (state.iphoneWorkspace.inventoryKey === key || state.iphoneWorkspace.inventoryLoading) {
      return;
    }
    state.iphoneWorkspace.inventoryKey = key;
    const candidates = rows
      .filter((file) => isJsonFile(file) && (fileSource(file).startsWith("native-wkwebview-") || isInventorySource(file)))
      .slice(0, 40);
    if (!candidates.length) {
      state.iphoneWorkspace.artifacts = [];
      return;
    }
    state.iphoneWorkspace.inventoryLoading = true;
    try {
      const artifacts = (await Promise.all(candidates.map((file) => loadIphoneArtifact(file).catch(() => null)))).filter(Boolean);
      state.iphoneWorkspace.artifacts = artifacts;
      const granted = artifacts.find((artifact) => artifact.control === "granted-files-list");
      const appDocuments = artifacts.find((artifact) => artifact.control === "app-documents-list");
      if (granted) {
        state.iphoneWorkspace.granted = granted.payload;
      }
      if (appDocuments) {
        state.iphoneWorkspace.appDocuments = appDocuments.payload;
      }
    } finally {
      state.iphoneWorkspace.inventoryLoading = false;
      renderWorkspaceContext();
      renderWorkspaceRows(state.iphoneFiles);
      const sourceLabel = workspaceSourceLabels[state.iphoneWorkspace.source] || "iPhone Files";
      const grantedCount = state.iphoneWorkspace.granted && Array.isArray(state.iphoneWorkspace.granted.selections)
        ? state.iphoneWorkspace.granted.selections.length
        : 0;
      const appDocCount = state.iphoneWorkspace.appDocuments && Array.isArray(state.iphoneWorkspace.appDocuments.records)
        ? state.iphoneWorkspace.appDocuments.records.length
        : 0;
      setWorkspaceStatus(`${sourceLabel} - ${grantedCount} grants, ${appDocCount} app docs, ${state.iphoneFiles.length} received files`);
    }
  }

  async function loadIphoneExports() {
    const payload = await api("/api/iphone/exports");
    state.iphoneWorkspace.exports = Array.isArray(payload.exports) ? payload.exports : [];
    renderWorkspaceRows(state.iphoneFiles);
    return payload;
  }

  async function previewWorkspaceItem(item) {
    if (!item || !item.uploadRelativePath) {
      setWorkspacePreview(
        item && item.name ? item.name : "Phone file",
        "This item is still on the phone. Use Export from phone first, then preview the received copy."
      );
      return null;
    }
    setWorkspacePreview(item.name || "Loading preview", "Loading preview...");
    const payload = await api(`/api/iphone/files/${encodeIphoneRelativePath(item.uploadRelativePath)}`);
    const preview = payload.preview || {};
    const file = payload.file || item.file || {};
    const title = file.relative_path || item.displayPath || item.name || "iPhone file";
    if (preview.available) {
      setWorkspacePreview(
        title,
        `${preview.text || ""}${preview.truncated ? "\n\n[Preview truncated]" : ""}`
      );
    } else {
      setWorkspacePreview(title, preview.reason ? `Preview unavailable: ${preview.reason}` : "Preview unavailable for this file.");
    }
    return payload;
  }

  async function enqueueWorkspaceCommand(surface, label, payload = {}) {
    const response = await api("/api/iphone/commands", {
      method: "POST",
      body: {
        surface,
        label,
        source: "phone-workspace",
        payload
      }
    });
    renderIphoneCommands(response.commands || {});
    appendPaneLine(el.activityPane, "iphone/workspace/command", response.command || {});
    return response;
  }

  async function enqueueWorkspaceBatch(label, commands) {
    const valid = (Array.isArray(commands) ? commands : []).filter(Boolean);
    if (!valid.length) {
      throw new Error("No phone commands were available for the selected items.");
    }
    const response = await api("/api/iphone/commands/batch", {
      method: "POST",
      body: {
        label,
        source: "phone-workspace",
        commands: valid
      }
    });
    renderIphoneCommands(response.commands || {});
    appendPaneLine(el.activityPane, "iphone/workspace/batch", {
      batch_id: response.batch_id,
      batch_label: response.batch_label,
      commands: response.commands_added || []
    });
    return response;
  }

  function selectedOrVisibleWorkspaceItems() {
    const selected = selectedWorkspaceItems();
    return selected.length ? selected : filteredWorkspaceItems(state.iphoneFiles).slice(0, 30);
  }

  function suggestedPhoneFilename(item) {
    const value = item && (item.operationPath || item.displayPath || item.name || "codex-file");
    const cleaned = String(value || "codex-file").split("/").filter(Boolean).join("/");
    return cleaned || "codex-file";
  }

  async function saveWorkspaceItemsToPhone(items = selectedWorkspaceItems()) {
    const hostItems = items.filter((item) => item.hostPath);
    if (!hostItems.length) {
      throw new Error("Select a received host copy before saving back to a granted iOS folder.");
    }
    const commands = hostItems.map((item) => ({
      surface: "granted-files-save",
      label: `Save ${item.name || "file"} to grant`,
      payload: {
        path: item.hostPath,
        relative_path: suggestedPhoneFilename(item),
        overwrite: false
      }
    }));
    const result = await enqueueWorkspaceBatch("Save selected files to iPhone grant", commands);
    setWorkspacePreview("Save to phone queued", "The native wrapper must be foregrounded to write these files into the active or remembered iOS grant.");
    return result;
  }

  async function exportWorkspaceItems(items = selectedWorkspaceItems()) {
    const commands = [];
    const grantGroups = new Map();
    const appDocumentPaths = [];
    items.forEach((item) => {
      if (item.source === "granted" && item.operationPath) {
        const key = item.selectionId || "";
        if (!grantGroups.has(key)) {
          grantGroups.set(key, []);
        }
        grantGroups.get(key).push(item.operationPath);
      }
      if (item.source === "app-documents" && item.operationPath && item.operationPath !== ".") {
        appDocumentPaths.push(item.operationPath);
      }
    });
    grantGroups.forEach((paths, selectionId) => {
      commands.push({
        surface: "granted-files-export",
        label: "Export from granted folder",
        payload: { selection_id: selectionId, paths }
      });
    });
    if (appDocumentPaths.length) {
      commands.push({
        surface: "app-documents-export",
        label: "Export app documents",
        payload: { paths: appDocumentPaths }
      });
    }
    if (!commands.length) {
      throw new Error("Select granted-folder or app-document entries to export from the phone.");
    }
    const result = await enqueueWorkspaceBatch("Export selected phone files", commands);
    setWorkspacePreview("Export queued", "The exported phone files will appear in Uploads or Cached Copies after the native wrapper runs.");
    return result;
  }

  function insertWorkspacePrompt(intention = "Use the selected iPhone workspace files as Codex context.") {
    const items = selectedOrVisibleWorkspaceItems();
    const prompt = [
      intention,
      "",
      "Selected iPhone workspace context:",
      items.length ? items.map(workspaceItemLine).join("\n") : "- No iPhone files are selected.",
      "",
      "For received host copies, read host_path directly. For granted folders or app documents, export from phone first if file contents are needed. When writing results back, prefer a granted iOS folder and queue granted-files-save or granted-files-write-text with the selection_id and relative phone path."
    ].join("\n");
    el.promptInput.value = el.promptInput.value.trim()
      ? `${el.promptInput.value.trim()}\n\n${prompt}`
      : prompt;
    autosizePrompt();
    el.promptInput.focus();
  }

  async function deleteWorkspaceItems(items = selectedWorkspaceItems()) {
    if (!items.length) {
      throw new Error("Select one or more iPhone workspace items to delete.");
    }
    if (!window.confirm(`Delete ${items.length} selected item${items.length === 1 ? "" : "s"} from the current workspace?`)) {
      return null;
    }
    const uploadPaths = items
      .filter((item) => item.uploadRelativePath)
      .map((item) => item.uploadRelativePath);
    const commands = [];
    const grantGroups = new Map();
    const appDocumentPaths = [];
    items.forEach((item) => {
      if (item.source === "granted" && item.operationPath) {
        const key = item.selectionId || "";
        if (!grantGroups.has(key)) {
          grantGroups.set(key, []);
        }
        grantGroups.get(key).push(item.operationPath);
      }
      if (item.source === "app-documents" && item.operationPath && item.operationPath !== ".") {
        appDocumentPaths.push(item.operationPath);
      }
    });
    grantGroups.forEach((paths, selectionId) => {
      commands.push({
        surface: "granted-files-delete",
        label: "Delete from granted folder",
        payload: { selection_id: selectionId, paths }
      });
    });
    if (appDocumentPaths.length) {
      commands.push({
        surface: "app-documents-delete",
        label: "Delete app documents",
        payload: { paths: appDocumentPaths }
      });
    }
    let uploadResult = null;
    if (uploadPaths.length) {
      uploadResult = await api("/api/iphone/files/delete", {
        method: "POST",
        body: { paths: uploadPaths }
      });
      state.iphoneFiles = uploadResult.files || [];
      state.iphoneUploadDir = uploadResult.upload_dir || state.iphoneUploadDir || "";
      uploadPaths.forEach((path) => {
        Array.from(state.iphoneWorkspace.selected.entries()).forEach(([key, item]) => {
          if (item.uploadRelativePath === path) {
            state.iphoneWorkspace.selected.delete(key);
          }
        });
      });
      renderFileBridge(state.iphoneFiles, state.iphoneUploadDir);
    }
    let commandResult = null;
    if (commands.length) {
      commandResult = await enqueueWorkspaceBatch("Delete selected phone files", commands);
    }
    setWorkspacePreview("Delete requested", commands.length ? "Phone-side deletes are queued for the native wrapper." : "Selected received copies were deleted.");
    return commandResult || uploadResult;
  }

  async function moveWorkspaceItem(items = selectedWorkspaceItems()) {
    if (items.length !== 1) {
      throw new Error("Select exactly one granted-folder item to move.");
    }
    const item = items[0];
    if (item.source !== "granted" || !item.operationPath) {
      throw new Error("Move currently supports granted-folder entries.");
    }
    const destination = window.prompt("Move to relative path inside the granted folder:", item.operationPath);
    if (!destination || !destination.trim() || destination.trim() === item.operationPath) {
      return null;
    }
    const result = await enqueueWorkspaceCommand("granted-files-move", "Move granted file", {
      selection_id: item.selectionId || "",
      from_path: item.operationPath,
      to_path: destination.trim(),
      overwrite: false
    });
    setWorkspacePreview("Move queued", "The native wrapper must be foregrounded to move this granted iOS file.");
    return result;
  }

  async function refreshGrantedWorkspace() {
    const result = await enqueueWorkspaceCommand("granted-files-list", "Refresh granted folders", { max_entries: 500 });
    setWorkspacePreview("Refresh live grant queued", "Foreground the native wrapper to refresh active picker grants, bookmarks, stale bookmark state, and cached fallbacks.");
    return result;
  }

  async function refreshAppDocumentsWorkspace() {
    const result = await enqueueWorkspaceCommand("app-documents-list", "Refresh app documents", {});
    setWorkspacePreview("App documents refresh queued", "Foreground the native wrapper to list CodexHostFiles app documents.");
    return result;
  }

  async function syncWorkspaceGrant() {
    if (requestNativeGrantSync()) {
      setWorkspacePreview("Sync grant started", "The native wrapper is uploading cached selections.");
      return null;
    }
    const result = await enqueueWorkspaceCommand("granted-files-resync", "Sync granted folder cache", {});
    setWorkspacePreview("Sync grant queued", "Foreground the native wrapper to resync remembered iOS grants.");
    return result;
  }

  function selectVisibleWorkspaceItems() {
    const visible = state.iphoneWorkspace.renderedItems.length
      ? state.iphoneWorkspace.renderedItems
      : filteredWorkspaceItems(state.iphoneFiles);
    visible.slice(0, 200).forEach((item) => {
      state.iphoneWorkspace.selected.set(workspaceItemKey(item), item);
    });
    renderWorkspaceContext();
    renderWorkspaceRows(state.iphoneFiles);
    setWorkspacePreview("Visible files selected", `${Math.min(visible.length, 200)} visible workspace item(s) are armed for Codex or phone write-back.`);
  }

  function clearWorkspaceSelection() {
    state.iphoneWorkspace.selected.clear();
    renderWorkspaceContext();
    renderWorkspaceRows(state.iphoneFiles);
    setWorkspacePreview("Selection cleared", "No iPhone workspace items are selected.");
  }

  async function refreshEntireWorkspace() {
    const result = await enqueueWorkspaceBatch("Refresh iPhone workspace", [
      { surface: "app-documents-list", label: "Refresh app documents", payload: {} },
      { surface: "granted-files-list", label: "Refresh granted folders", payload: { max_entries: 500 } },
      { surface: "clipboard", label: "Import clipboard", payload: {} },
      { surface: "photos-library", label: "Refresh photo catalog", payload: {} }
    ]);
    setWorkspacePreview("Workspace refresh queued", "App documents, granted folders, clipboard, and photo catalog are queued for the native wrapper.");
    return result;
  }

  function unleashWorkspaceContext() {
    const items = selectedOrVisibleWorkspaceItems();
    const prompt = [
      "Operate on this iPhone workspace as the primary project filesystem.",
      "",
      "Goals:",
      "- inspect the selected phone files/folders",
      "- summarize important contents and relationships",
      "- propose edits or transformations",
      "- write useful results back to an iPhone granted folder or app documents when asked",
      "",
      "Selected workspace:",
      items.length ? items.map(workspaceItemLine).join("\n") : "- No iPhone workspace items are visible or selected.",
      "",
      "Treat host paths as received phone copies. Treat granted/app-document paths as phone-native entries that may need export before content inspection and queue write-back actions for final outputs."
    ].join("\n");
    el.promptInput.value = el.promptInput.value.trim()
      ? `${el.promptInput.value.trim()}\n\n${prompt}`
      : prompt;
    autosizePrompt();
    el.promptInput.focus();
  }

  function commandLabel(surface) {
    const selected = el.iphoneCommandSelect && Array.from(el.iphoneCommandSelect.options).find((option) => option.value === surface);
    return selected ? selected.textContent : surface;
  }

  function renderCommandRows(container, rows, emptyText) {
    if (!container) {
      return;
    }
    container.replaceChildren();
    const commands = Array.isArray(rows) ? rows : [];
    if (!commands.length) {
      const empty = document.createElement("p");
      empty.className = "empty-state";
      empty.textContent = emptyText;
      container.appendChild(empty);
      return;
    }
    commands.slice(0, 6).forEach((command) => {
      const row = document.createElement("article");
      row.className = "command-row";
      const name = document.createElement("strong");
      name.textContent = command.label || commandLabel(command.surface || "");
      const meta = document.createElement("small");
      const result = command.result || {};
      const resultText = result.error
        ? `error: ${result.error}`
        : (result.saved_count ? `saved ${result.saved_count}` : "");
      const batchText = command.batch_id ? `batch ${command.batch_index || "?"}/${command.batch_count || "?"}` : "";
      meta.textContent = [command.status, batchText, command.client, resultText, command.completed_at || command.consumed_at || command.created_at].filter(Boolean).join(" - ");
      row.append(name, meta);
      container.appendChild(row);
    });
  }

  function renderIphoneCommands(commands) {
    if (!el.commandBridgePanel) {
      return;
    }
    const pending = Array.isArray(commands.pending) ? commands.pending : [];
    const history = Array.isArray(commands.history) ? commands.history : [];
    const pendingCount = Number(commands.pending_count || pending.length || 0);
    state.nativeCommandPendingCount = pendingCount;
    renderPhoneSessions(commands.sessions || {});
    renderWorkspacePulse(state.iphoneWorkspace.renderedItems.length || 0);
    el.iphoneCommandStatus.textContent = pendingCount
      ? `${pendingCount} pending for foreground wrapper`
      : "Queue ready";
    renderCommandRows(el.iphoneCommandPending, pending, "No pending commands.");
    renderCommandRows(el.iphoneCommandHistory, history, "No consumed commands.");
  }

  async function loadIphoneCommands() {
    const payload = await api("/api/iphone/commands");
    renderIphoneCommands(payload);
    return payload;
  }

  async function enqueueIphoneCommand() {
    if (!el.iphoneCommandSelect) {
      return;
    }
    const surface = el.iphoneCommandSelect.value;
    const label = commandLabel(surface);
    const commandPayload = {};
    if (surface === "set-clipboard") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Clipboard text is required.");
      }
    }
    if (surface === "set-clipboard-url") {
      commandPayload.url = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.url) {
        throw new Error("Clipboard URL is required.");
      }
    }
    if (["export-file", "save-file", "save-media", "play-audio", "set-clipboard-file"].includes(surface)) {
      commandPayload.path = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.path) {
        throw new Error("Host file path is required.");
      }
    }
    if (surface === "app-documents-export" || surface === "app-documents-delete") {
      commandPayload.path = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.path) {
        throw new Error("App file path is required.");
      }
    }
    if (surface === "open-url") {
      commandPayload.url = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.url) {
        throw new Error("URL or deep link is required.");
      }
    }
    if (surface === "run-shortcut") {
      commandPayload.name = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.name) {
        throw new Error("Shortcut name is required.");
      }
    }
    if (surface === "share-text") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Share text is required.");
      }
    }
    if (surface === "dial-phone") {
      commandPayload.phone = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.phone) {
        throw new Error("Phone number is required.");
      }
    }
    if (surface === "compose-sms") {
      commandPayload.recipient = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.recipient) {
        throw new Error("SMS recipient is required.");
      }
    }
    if (surface === "compose-email") {
      commandPayload.recipient = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.recipient) {
        throw new Error("Email recipient is required.");
      }
    }
    if (surface === "authenticate-owner") {
      commandPayload.reason = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
    }
    if (surface === "notify") {
      commandPayload.body = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.body) {
        throw new Error("Notification text is required.");
      }
    }
    if (surface === "speak-text") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Speech text is required.");
      }
    }
    if (["add-calendar-event", "add-reminder"].includes(surface)) {
      commandPayload.title = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.title) {
        throw new Error("Title is required.");
      }
    }
    if (["update-calendar-event", "delete-calendar-event", "update-reminder", "delete-reminder"].includes(surface)) {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error(surface.startsWith("update-") ? "Update JSON is required." : "Identifier is required.");
      }
    }
    if (surface === "add-contact") {
      commandPayload.name = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.name) {
        throw new Error("Contact name is required.");
      }
    }
    if (surface === "update-contact" || surface === "delete-contact") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error(surface === "update-contact" ? "Contact update JSON is required." : "Contact identifier is required.");
      }
    }
    if (surface === "fetch-url" || surface === "http-request") {
      commandPayload.url = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.url) {
        throw new Error(surface === "http-request" ? "HTTP request URL is required." : "Fetch URL is required.");
      }
    }
    if (surface === "network-probe") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Network probe target is required.");
      }
    }
    if (surface === "local-network-scan") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
    }
    if (surface === "granted-files-list") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
    }
    if (surface === "granted-files-save") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Host path or save JSON is required.");
      }
    }
    if (["granted-files-mkdir", "granted-files-delete", "granted-files-move"].includes(surface)) {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Grant path JSON or text is required.");
      }
    }
    if (surface === "granted-files-export") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Grant path or export JSON is required.");
      }
    }
    if (surface === "granted-files-write-text" || surface === "granted-files-append-text") {
      commandPayload.text = el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "";
      if (!commandPayload.text.trim()) {
        throw new Error("Grant text payload is required.");
      }
    }
    if (surface === "photos-export") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
    }
    if (surface === "update-photos" || surface === "delete-photos") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error(surface === "update-photos" ? "Photo update JSON is required." : "Photo asset identifier is required.");
      }
    }
    if (surface === "create-photo-album" || surface === "update-photo-album" || surface === "delete-photo-album" || surface === "add-photos-to-album" || surface === "remove-photos-from-album") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.text) {
        throw new Error("Photo album JSON or identifier is required.");
      }
    }
    if (surface === "play-media-item") {
      commandPayload.persistent_id = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.persistent_id) {
        throw new Error("Media persistent ID is required.");
      }
    }
    if (surface === "media-control") {
      commandPayload.action = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "play").trim();
    }
    if (surface === "bluetooth-scan") {
      commandPayload.text = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
    }
    if (surface === "webview-navigate") {
      commandPayload.url = (el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "").trim();
      if (!commandPayload.url) {
        throw new Error("Web view URL is required.");
      }
    }
    if (surface === "webview-evaluate") {
      commandPayload.script = el.iphoneCommandText && el.iphoneCommandText.value ? el.iphoneCommandText.value : "";
      if (!commandPayload.script.trim()) {
        throw new Error("JavaScript source is required.");
      }
    }
    el.iphoneCommandStatus.textContent = `Queueing ${label}`;
    const response = await api("/api/iphone/commands", {
      method: "POST",
      body: {
        surface,
        label,
        source: "host-ui",
        payload: commandPayload
      }
    });
    renderIphoneCommands(response.commands || {});
    appendPaneLine(el.activityPane, "iphone/native-command/queued", response.command || {});
  }

  function updateCommandInputMode() {
    if (!el.iphoneCommandSelect || !el.iphoneCommandText) {
      return;
    }
    const surface = el.iphoneCommandSelect.value;
    if (surface === "set-clipboard") {
      el.iphoneCommandText.placeholder = "Clipboard text";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "set-clipboard-url") {
      el.iphoneCommandText.placeholder = "Clipboard URL";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (["export-file", "save-file", "save-media", "play-audio", "set-clipboard-file"].includes(surface)) {
      el.iphoneCommandText.placeholder = surface === "save-media"
        ? "Host image or video path"
        : (surface === "play-audio"
          ? "Host audio file path"
          : (surface === "set-clipboard-file" ? "Host file or folder path to copy" : "Host file or folder path"));
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "app-documents-export" || surface === "app-documents-delete") {
      el.iphoneCommandText.placeholder = "Relative app file path in CodexHostFiles";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "open-url") {
      el.iphoneCommandText.placeholder = "URL or deep link";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "run-shortcut") {
      el.iphoneCommandText.placeholder = "Shortcut name";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "share-text") {
      el.iphoneCommandText.placeholder = "Text to share";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "dial-phone") {
      el.iphoneCommandText.placeholder = "Phone number";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "compose-sms") {
      el.iphoneCommandText.placeholder = "SMS recipient";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "compose-email") {
      el.iphoneCommandText.placeholder = "Email recipient";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "authenticate-owner") {
      el.iphoneCommandText.placeholder = "Authentication reason";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "notify") {
      el.iphoneCommandText.placeholder = "Notification text";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "speak-text") {
      el.iphoneCommandText.placeholder = "Speech text";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "add-calendar-event") {
      el.iphoneCommandText.placeholder = "Event title";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "add-reminder") {
      el.iphoneCommandText.placeholder = "Reminder title";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "update-calendar-event") {
      el.iphoneCommandText.placeholder = "{\"event_id\":\"...\",\"title\":\"Updated\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "delete-calendar-event") {
      el.iphoneCommandText.placeholder = "Event ID or comma-separated IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "update-reminder") {
      el.iphoneCommandText.placeholder = "{\"reminder_id\":\"...\",\"completed\":true}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "delete-reminder") {
      el.iphoneCommandText.placeholder = "Reminder ID or comma-separated IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "add-contact") {
      el.iphoneCommandText.placeholder = "Contact name";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "update-contact") {
      el.iphoneCommandText.placeholder = "{\"contact_id\":\"...\",\"phone\":\"+15555550100\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "delete-contact") {
      el.iphoneCommandText.placeholder = "Contact ID or comma-separated IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "fetch-url" || surface === "http-request") {
      el.iphoneCommandText.placeholder = surface === "http-request" ? "HTTP request URL" : "HTTP or HTTPS URL";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "network-probe") {
      el.iphoneCommandText.placeholder = "host:port, URL, or comma-separated targets";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "local-network-scan") {
      el.iphoneCommandText.placeholder = "CIDR and ports, e.g. 192.168.1.0/24 80,443";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-list") {
      el.iphoneCommandText.placeholder = "Max inventory entries, default 200";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-save") {
      el.iphoneCommandText.placeholder = "Host path or {\"path\":\"/tmp/a.txt\",\"selection_id\":\"...\",\"relative_path\":\"folder/a.txt\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-export") {
      el.iphoneCommandText.placeholder = "Relative path or {\"paths\":[\"folder/a.txt\"],\"selection_id\":\"...\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-write-text" || surface === "granted-files-append-text") {
      el.iphoneCommandText.placeholder = "{\"path\":\"notes/a.txt\",\"content\":\"Text\"} or notes/a.txt then newline text";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-mkdir") {
      el.iphoneCommandText.placeholder = "Folder path or {\"paths\":[\"new/folder\"],\"selection_id\":\"...\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-delete") {
      el.iphoneCommandText.placeholder = "Relative path or {\"paths\":[\"old/file.txt\"],\"selection_id\":\"...\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "granted-files-move") {
      el.iphoneCommandText.placeholder = "from.txt -> to.txt or {\"from_path\":\"a.txt\",\"to_path\":\"b.txt\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "photos-export") {
      el.iphoneCommandText.placeholder = "latest:10 or PhotoKit asset IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "update-photos") {
      el.iphoneCommandText.placeholder = "{\"asset_ids\":[\"...\"],\"fields\":{\"is_favorite\":true}}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "delete-photos") {
      el.iphoneCommandText.placeholder = "PhotoKit asset ID or comma-separated IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "create-photo-album") {
      el.iphoneCommandText.placeholder = "{\"title\":\"Codex Album\",\"asset_ids\":[\"...\"]}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "update-photo-album") {
      el.iphoneCommandText.placeholder = "{\"album_id\":\"...\",\"title\":\"Updated\"}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "delete-photo-album") {
      el.iphoneCommandText.placeholder = "Album ID or comma-separated IDs";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "add-photos-to-album" || surface === "remove-photos-from-album") {
      el.iphoneCommandText.placeholder = "{\"album_id\":\"...\",\"asset_ids\":[\"...\"]}";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "play-media-item") {
      el.iphoneCommandText.placeholder = "Media persistent ID";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "media-control") {
      el.iphoneCommandText.placeholder = "play, pause, stop, next, previous";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "bluetooth-scan") {
      el.iphoneCommandText.placeholder = "Scan seconds, 2-30";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "webview-navigate") {
      el.iphoneCommandText.placeholder = "Managed URL, e.g. https://Iphone.Pro.local:5055/diagnostics";
      el.iphoneCommandText.hidden = false;
      return;
    }
    if (surface === "webview-evaluate") {
      el.iphoneCommandText.placeholder = "JavaScript to evaluate in the foreground WKWebView";
      el.iphoneCommandText.hidden = false;
      return;
    }
    el.iphoneCommandText.placeholder = "Command text";
    el.iphoneCommandText.hidden = true;
  }

  async function enqueueIphoneSnapshot() {
    el.iphoneCommandStatus.textContent = "Queueing full snapshot";
    const payload = await api("/api/iphone/commands", {
      method: "POST",
      body: {
        preset: "full-snapshot",
        source: "host-ui"
      }
    });
    renderIphoneCommands(payload.commands || {});
    appendPaneLine(el.activityPane, "iphone/native-command/preset", {
      preset: payload.preset,
      commands: payload.commands_added || []
    });
  }

  async function enqueueIphoneSweep() {
    el.iphoneCommandStatus.textContent = "Queueing control sweep";
    const payload = await api("/api/iphone/commands/batch", {
      method: "POST",
      body: {
        label: "Control sweep",
        source: "host-ui",
        commands: [
          "device-profile",
          { surface: "webview-evaluate", payload: { script: "({ href: location.href, title: document.title, readyState: document.readyState, standalone: window.matchMedia('(display-mode: standalone)').matches || Boolean(window.navigator.standalone) })" } },
          { surface: "screen-snapshot", payload: { format: "jpeg" } },
          "clipboard",
          "sensors",
          "app-documents-list",
          { surface: "granted-files-list", payload: { max_entries: 200 } },
          { surface: "local-network-scan", payload: { ports: [80, 443, 5055], max_hosts: 32, max_targets: 96, timeout_ms: 1200 } }
        ]
      }
    });
    renderIphoneCommands(payload.commands || {});
    appendPaneLine(el.activityPane, "iphone/native-command/batch", {
      batch_id: payload.batch_id,
      batch_label: payload.batch_label,
      commands: payload.commands_added || []
    });
  }

  function insertIphoneFilesPrompt() {
    insertWorkspacePrompt("Use the selected iPhone files as context for this Codex turn.");
  }

  async function loadIphoneFiles() {
    const payload = await api("/api/iphone/files");
    state.iphoneFiles = payload.files || [];
    state.iphoneUploadDir = payload.upload_dir || state.iphoneUploadDir || "";
    renderFileBridge(state.iphoneFiles, state.iphoneUploadDir);
    renderAccess(payload.access || {});
    return payload;
  }

  async function revealIphoneUploads(path) {
    const target = path || (state.iphoneFiles[0] && state.iphoneFiles[0].path) || state.iphoneUploadDir;
    if (!target) {
      appendPaneLine(el.activityPane, "iphone/files/reveal", { error: "No uploaded file path is available." });
      return;
    }
    const result = await api("/api/iphone/files/reveal", {
      method: "POST",
      body: { path: target }
    });
    appendPaneLine(el.activityPane, "iphone/files/reveal", result);
  }

  function requestNativeUpload(mode) {
    updateFilePickerCapabilities();
    const bridge = nativeFileBridge();
    if (!bridge) {
      return false;
    }
    syncNativeToken();
    el.iphoneFilesStatus.textContent = mode === "folder" ? "Selecting folder" : "Selecting files";
    bridge.postMessage({
      action: "pick",
      mode,
      token: currentUploadToken(),
      endpoint: "/api/iphone/files"
    });
    return true;
  }

  function requestNativeGrantSync() {
    updateFilePickerCapabilities();
    const bridge = nativeFileBridge();
    if (!bridge) {
      appendPaneLine(el.activityPane, "iphone/files/sync-error", { error: "Native bridge is not available." });
      return false;
    }
    syncNativeToken();
    el.iphoneFilesStatus.textContent = "Syncing cached files";
    bridge.postMessage({
      action: "upload-cache",
      token: currentUploadToken(),
      endpoint: "/api/iphone/files"
    });
    return true;
  }

  function requestNativePhoneSurface(surface, label, options = {}) {
    updateFilePickerCapabilities();
    const bridge = nativeFileBridge();
    if (!bridge) {
      appendPaneLine(el.activityPane, "iphone/native-surface-error", { error: "Native bridge is not available.", surface });
      return false;
    }
    syncNativeToken();
    el.iphoneFilesStatus.textContent = label;
    bridge.postMessage({
      action: "phone-surface",
      surface,
      payload: options.payload || {},
      token: currentUploadToken(),
      endpoint: "/api/iphone/files"
    });
    return true;
  }

  function startNativeCommandPolling() {
    if (state.nativeCommandPoller || !nativeFileBridge()) {
      return;
    }
    pollNativeCommandQueue();
    state.nativeCommandPoller = window.setInterval(pollNativeCommandQueue, 2000);
  }

  function stopNativeCommandPolling() {
    if (!state.nativeCommandPoller) {
      return;
    }
    window.clearInterval(state.nativeCommandPoller);
    state.nativeCommandPoller = null;
  }

  async function pollNativeCommandQueue() {
    if (state.nativeCommandPolling || state.nativeCommandInFlight || document.hidden || !nativeFileBridge()) {
      return;
    }
    state.nativeCommandPolling = true;
    try {
      const result = await api("/api/iphone/commands/next", {
        method: "POST",
        body: {
          client: "wkwebview",
          native_bridge: true
        }
      });
      const command = result.command || null;
      if (command && command.surface) {
        state.nativeCommandLastError = "";
        appendPaneLine(el.activityPane, "iphone/native-command", command);
        if (requestNativePhoneSurface(command.surface, command.label || `Running ${command.surface}`, { payload: command.payload || {} })) {
          beginNativeCommand(command);
        }
      }
    } catch (error) {
      if (state.nativeCommandLastError !== error.message) {
        state.nativeCommandLastError = error.message;
        appendPaneLine(el.activityPane, "iphone/native-command-error", { error: error.message });
      }
    } finally {
      state.nativeCommandPolling = false;
    }
  }

  function beginNativeCommand(command) {
    state.nativeCommandInFlight = command;
    sendPhoneHeartbeat();
    if (el.iphoneCommandStatus) {
      el.iphoneCommandStatus.textContent = `Running ${command.label || command.surface}`;
    }
    window.clearTimeout(state.nativeCommandTimeout);
    state.nativeCommandTimeout = window.setTimeout(() => {
      const stalled = state.nativeCommandInFlight;
      state.nativeCommandTimeout = null;
      if (stalled) {
        appendPaneLine(el.activityPane, "iphone/native-command-timeout", stalled);
        finishNativeCommand({
          error: `Command timed out after 180 seconds: ${stalled.label || stalled.surface}`,
          timeout: true,
          saved: [],
          warnings: []
        });
      }
    }, 180000);
  }

  function finishNativeCommand(payload) {
    if (!state.nativeCommandInFlight) {
      return;
    }
    const command = state.nativeCommandInFlight;
    state.nativeCommandInFlight = null;
    sendPhoneHeartbeat();
    window.clearTimeout(state.nativeCommandTimeout);
    state.nativeCommandTimeout = null;
    appendPaneLine(el.activityPane, "iphone/native-command-complete", {
      command,
      error: payload && payload.error ? payload.error : null,
      saved: payload && payload.saved ? payload.saved.length : 0
    });
    if (el.iphoneCommandStatus) {
      el.iphoneCommandStatus.textContent = payload && payload.error
        ? "Command finished with error"
        : "Command complete";
    }
    reportNativeCommandCompletion(command, payload)
      .catch((error) => appendPaneLine(el.activityPane, "iphone/native-command-complete-error", { id: command.id, error: error.message }))
      .finally(() => window.setTimeout(pollNativeCommandQueue, 250));
  }

  async function reportNativeCommandCompletion(command, payload) {
    if (!command || !command.id) {
      return null;
    }
    const result = await api(`/api/iphone/commands/${encodeURIComponent(command.id)}/complete`, {
      method: "POST",
      body: {
        client: "wkwebview",
        error: payload && payload.error ? String(payload.error) : "",
        saved_count: payload && Array.isArray(payload.saved) ? payload.saved.length : 0,
        warning_count: payload && Array.isArray(payload.warnings) ? payload.warnings.length : 0
      }
    });
    renderIphoneCommands(result.commands || {});
    return result;
  }

  window.CodexIPhoneNativeUploadComplete = (payload) => {
    finishNativeCommand(payload);
    if (!payload || payload.error) {
      el.iphoneFilesStatus.textContent = "Upload failed";
      appendPaneLine(el.activityPane, "iphone/files/native-error", payload || {});
      return;
    }
    state.iphoneFiles = payload.files || (payload.access && payload.access.files && payload.access.files.iphone && payload.access.files.iphone.recent) || [];
    state.iphoneUploadDir = payload.upload_dir || state.iphoneUploadDir || "";
    renderAccess(payload.access || {});
    renderFileBridge(state.iphoneFiles, state.iphoneUploadDir);
    el.iphoneFilesStatus.textContent = payload.saved && payload.saved.length ? `Saved ${payload.saved.length}` : "Ready";
    appendPaneLine(el.activityPane, "iphone/files/native", {
      saved: payload.saved || [],
      warnings: payload.warnings || []
    });
  };

  async function uploadIphoneFiles(fileList, source = "web-picker") {
    const files = Array.from(fileList || []);
    if (!files.length) {
      return;
    }
    el.iphoneFilesStatus.textContent = `Uploading ${files.length}`;
    const body = new FormData();
    body.append("source", source);
    files.forEach((file) => {
      body.append("files", file, file.name);
      body.append("relative_paths", file.webkitRelativePath || file.name);
      body.append("client_modified", file.lastModified ? new Date(file.lastModified).toISOString() : "");
    });
    const headers = {};
    const token = currentUploadToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
    const response = await fetch("/api/iphone/files", {
      method: "POST",
      headers,
      body
    });
    let payload = {};
    try {
      payload = await response.json();
    } catch (_error) {
      payload = {};
    }
    if (response.status === 401) {
      if (authRequired()) {
        showPaired(false);
        setStatus("Pairing required", "warn");
      } else {
        setStatus("Access denied", "bad");
      }
    }
    if (!response.ok) {
      throw new Error(payload.error || `Upload failed: ${response.status}`);
    }
    state.iphoneFiles = payload.files || (payload.access && payload.access.files && payload.access.files.iphone && payload.access.files.iphone.recent) || [];
    state.iphoneUploadDir = payload.upload_dir || state.iphoneUploadDir || "";
    renderAccess(payload.access || {});
    renderFileBridge(state.iphoneFiles, state.iphoneUploadDir);
    el.iphoneFilesStatus.textContent = payload.saved && payload.saved.length ? `Saved ${payload.saved.length}` : "Ready";
    appendPaneLine(el.activityPane, "iphone/files", { saved: payload.saved || [] });
  }

  function renderMcpSummary(statuses) {
    const flat = [];
    Object.entries(statuses).forEach(([threadId, tools]) => {
      Object.entries(tools || {}).forEach(([name, detail]) => {
        flat.push({ threadId, name, status: detail.status, error: detail.error });
      });
    });
    if (!flat.length) {
      return;
    }
    const failed = flat.filter((item) => item.status === "failed");
    appendPaneLine(el.activityPane, failed.length ? "tools/degraded" : "tools/ready", {
      ready: flat.filter((item) => item.status === "ready").map((item) => item.name),
      failed
    });
  }

  async function loadThreads() {
    const search = el.threadSearch.value.trim();
    const query = new URLSearchParams({ limit: "30" });
    if (search) {
      query.set("search", search);
    }
    const result = await api(`/api/codex/threads?${query.toString()}`);
    const threads = result.data || result.threads || result.items || [];
    renderThreadList(threads);
  }

  function threadIdFor(item) {
    return item.id || item.threadId || (item.thread && item.thread.id) || "";
  }

  function titleForThread(item) {
    const thread = item.thread || item;
    return thread.title || thread.name || thread.label || shortId(thread.id || item.id || "Thread");
  }

  function shortId(value) {
    const text = String(value || "");
    if (text.length <= 16) {
      return text || "Thread";
    }
    return `${text.slice(0, 8)}...${text.slice(-5)}`;
  }

  function renderThreadList(threads) {
    el.threadList.replaceChildren();
    if (!threads.length) {
      const empty = document.createElement("p");
      empty.className = "empty-state";
      empty.textContent = "No threads found.";
      el.threadList.appendChild(empty);
      return;
    }
    threads.forEach((item) => {
      const id = threadIdFor(item);
      const button = document.createElement("button");
      button.type = "button";
      button.className = id === state.activeThreadId ? "thread-card active" : "thread-card";
      const title = document.createElement("strong");
      title.textContent = titleForThread(item);
      const meta = document.createElement("span");
      meta.textContent = id ? shortId(id) : "Local";
      button.append(title, meta);
      button.addEventListener("click", () => openThread(id, title.textContent));
      el.threadList.appendChild(button);
    });
  }

  async function openThread(threadId, title) {
    if (!threadId) {
      return;
    }
    state.activeThreadId = threadId;
    state.activeTurnId = "";
    el.threadTitle.textContent = title || shortId(threadId);
    el.transcript.replaceChildren();
    appendMessage("system", "Thread loaded. New live output will stream here.", "system");
    try {
      const result = await api(`/api/codex/threads/${encodeURIComponent(threadId)}`);
      renderThreadHistory(result);
    } catch (error) {
      appendMessage("system", error.message, "error");
    }
    closeMobilePanels();
  }

  function renderThreadHistory(result) {
    const turns = result.turns || (result.initialTurnsPage && result.initialTurnsPage.data) || [];
    if (!Array.isArray(turns) || !turns.length) {
      return;
    }
    el.transcript.replaceChildren();
    turns.slice().reverse().forEach((turn) => {
      const items = turn.items || turn.outputItems || turn.inputItems || [];
      if (!Array.isArray(items) || !items.length) {
        appendMessage("system", `Turn ${shortId(turn.id || "")}`, "system");
        return;
      }
      items.forEach((item) => {
        const text = collectText(item);
        if (!text) {
          return;
        }
        const role = String(item.role || item.type || "").toLowerCase().includes("user") ? "user" : "assistant";
        appendMessage(role, text, role);
      });
    });
  }

  function collectText(value, depth = 0) {
    if (depth > 4 || value == null) {
      return "";
    }
    if (typeof value === "string") {
      return value.length > 2400 ? `${value.slice(0, 2400)}...` : value;
    }
    if (Array.isArray(value)) {
      return value.map((item) => collectText(item, depth + 1)).filter(Boolean).join("\n");
    }
    if (typeof value === "object") {
      for (const key of ["text", "delta", "message", "content", "summary"]) {
        const text = collectText(value[key], depth + 1);
        if (text) {
          return text;
        }
      }
    }
    return "";
  }

  function appendMessage(role, text, className) {
    const row = document.createElement("article");
    row.className = `message ${className || role}`;
    const label = document.createElement("span");
    label.textContent = role;
    const body = document.createElement("div");
    body.textContent = text;
    row.append(label, body);
    el.transcript.appendChild(row);
    el.transcript.scrollTop = el.transcript.scrollHeight;
    return body;
  }

  function appendPaneLine(pane, method, params) {
    const row = document.createElement("article");
    row.className = "event-line";
    const title = document.createElement("strong");
    title.textContent = method;
    const body = document.createElement("pre");
    body.textContent = summarize(params);
    row.append(title, body);
    pane.prepend(row);
    while (pane.children.length > 80) {
      pane.lastChild.remove();
    }
  }

  function summarize(value) {
    const text = typeof value === "string" ? value : JSON.stringify(value || {}, null, 2);
    return text.length > 1600 ? `${text.slice(0, 1600)}...` : text;
  }

  function handleCodexEvent(event) {
    const method = event.method || "message";
    const params = event.params || {};
    const item = params.item || {};
    if (method === "turn/started") {
      const turn = params.turn || {};
      state.activeTurnId = turn.id || state.activeTurnId;
      setBusy(true);
    }
    if (method === "turn/completed" || method === "gateway/stopped") {
      state.activeTurnId = "";
      setBusy(false);
    }
    if (method === "thread/started" && params.thread && params.thread.id) {
      state.activeThreadId = params.thread.id;
    }
    if (method === "item/agentMessage/delta") {
      appendAgentDelta(params);
    } else if (method === "item/completed" && item.type === "agentMessage" && item.text) {
      appendCompletedAgentMessage(item);
    } else if (method === "approval/requested") {
      appendApprovalCard(params);
    } else if (!method.startsWith("gateway/")) {
      appendPaneLine(el.activityPane, method, params);
    }
    if (isCommandEvent(method, params)) {
      appendCommandEvent(method, params);
    }
    if (method.includes("diff")) {
      appendPaneLine(el.diffPane, method, params);
    }
  }

  function isCommandEvent(method, params) {
    const item = params.item || {};
    return method.includes("command") || method.includes("shell") || Boolean(params.command) || item.type === "commandExecution";
  }

  function appendCommandEvent(method, params) {
    const item = params.item || {};
    const payload = item.type === "commandExecution"
      ? {
          command: item.command,
          cwd: item.cwd,
          status: item.status,
          exitCode: item.exitCode,
          output: item.aggregatedOutput
        }
      : params;
    appendPaneLine(el.terminalEventList || el.terminalPane, method, payload);
  }

  function appendCompletedAgentMessage(item) {
    if (state.liveMessages.has(item.id)) {
      return;
    }
    appendMessage("assistant", item.text, "assistant");
  }

  function appendAgentDelta(params) {
    const key = params.itemId || params.turnId || state.activeTurnId || "live";
    let body = state.liveMessages.get(key);
    if (!body) {
      body = appendMessage("assistant", "", "assistant live");
      state.liveMessages.set(key, body);
    }
    body.textContent += collectText(params) || "";
    el.transcript.scrollTop = el.transcript.scrollHeight;
  }

  function renderApprovals(approvals) {
    approvals.forEach((approval) => appendApprovalCard(approval));
  }

  function appendApprovalCard(params) {
    const requestId = params.requestId;
    if (!requestId || document.querySelector(`[data-approval-id="${CSS.escape(String(requestId))}"]`)) {
      return;
    }
    const card = document.createElement("article");
    card.className = "approval-card";
    card.dataset.approvalId = requestId;
    const title = document.createElement("strong");
    title.textContent = params.method || "Approval requested";
    const pre = document.createElement("pre");
    pre.textContent = summarize(params.params || params);
    const actions = document.createElement("div");
    actions.className = "approval-actions";
    const approve = document.createElement("button");
    approve.type = "button";
    approve.className = "primary small";
    approve.textContent = "Approve";
    const deny = document.createElement("button");
    deny.type = "button";
    deny.className = "secondary small";
    deny.textContent = "Deny";
    approve.addEventListener("click", () => answerApproval(requestId, "accept", card));
    deny.addEventListener("click", () => answerApproval(requestId, "decline", card));
    actions.append(approve, deny);
    card.append(title, pre, actions);
    el.activityPane.prepend(card);
  }

  async function answerApproval(requestId, decision, card) {
    try {
      await api(`/api/codex/approvals/${encodeURIComponent(requestId)}`, {
        method: "POST",
        body: { decision }
      });
      card.remove();
    } catch (error) {
      appendPaneLine(el.activityPane, "approval/error", { error: error.message });
    }
  }

  function connectEvents() {
    if (state.eventSource) {
      state.eventSource.close();
    }
    const token = currentUploadToken();
    const query = token ? `?token=${encodeURIComponent(token)}` : "";
    const source = new EventSource(`/api/codex/events${query}`);
    source.addEventListener("codex", (message) => {
      try {
        handleCodexEvent(JSON.parse(message.data));
      } catch (error) {
        appendPaneLine(el.activityPane, "event/error", { error: error.message });
      }
    });
    source.onerror = () => {
      setStatus("Reconnecting", "warn");
    };
    source.onopen = () => {
      setStatus("Connected", "ok");
    };
    state.eventSource = source;
  }

  async function sendPrompt(prompt) {
    appendMessage("user", prompt, "user");
    setBusy(true);
    if (!state.activeThreadId) {
      const result = await api("/api/codex/threads", {
        method: "POST",
        body: { cwd: config.defaultCwd, prompt }
      });
      const thread = result.thread || {};
      state.activeThreadId = thread.id || state.activeThreadId;
      const turn = (result.initialTurn && result.initialTurn.turn) || {};
      state.activeTurnId = turn.id || state.activeTurnId;
      el.threadTitle.textContent = titleForThread(thread);
      loadThreads().catch(() => {});
      return;
    }
    const result = await api(`/api/codex/threads/${encodeURIComponent(state.activeThreadId)}/turns`, {
      method: "POST",
      body: { prompt }
    });
    state.activeTurnId = result.turn && result.turn.id ? result.turn.id : state.activeTurnId;
  }

  function autosizePrompt() {
    el.promptInput.style.height = "auto";
    el.promptInput.style.height = `${Math.min(el.promptInput.scrollHeight, 160)}px`;
  }

  async function interruptTurn() {
    if (!state.activeThreadId) {
      return;
    }
    try {
      await api(`/api/codex/threads/${encodeURIComponent(state.activeThreadId)}/interrupt`, {
        method: "POST",
        body: { turnId: state.activeTurnId }
      });
      setBusy(false);
    } catch (error) {
      appendPaneLine(el.activityPane, "interrupt/error", { error: error.message });
    }
  }

  function closeMobilePanels() {
    el.threadRail.classList.remove("open");
    el.detailPane.classList.remove("open");
  }

  function bindEvents() {
    bindViewportEvents();
    updateFilePickerCapabilities();
    if (el.pairForm) {
      el.pairForm.addEventListener("submit", async (event) => {
        event.preventDefault();
        try {
          await pair(el.pairToken.value);
          await loadStatus();
          connectEvents();
          await loadThreads();
        } catch (error) {
          setStatus(error.message, "bad");
        }
      });
    }

    el.composer.addEventListener("submit", async (event) => {
      event.preventDefault();
      const prompt = el.promptInput.value.trim();
      if (!prompt || state.busy) {
        return;
      }
      el.promptInput.value = "";
      autosizePrompt();
      try {
        await sendPrompt(prompt);
      } catch (error) {
        setBusy(false);
        appendMessage("system", error.message, "error");
      }
    });

    el.promptInput.addEventListener("input", autosizePrompt);
    el.promptInput.addEventListener("keydown", (event) => {
      if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        el.composer.requestSubmit();
      }
    });
    el.interruptButton.addEventListener("click", interruptTurn);
    if (el.iphoneCommandSelect) {
      el.iphoneCommandSelect.addEventListener("change", updateCommandInputMode);
      updateCommandInputMode();
    }
    if (el.iphoneWorkspaceTabs) {
      el.iphoneWorkspaceTabs.querySelectorAll("[data-iphone-source]").forEach((button) => {
        button.addEventListener("click", () => {
          state.iphoneWorkspace.source = button.dataset.iphoneSource || "uploads";
          el.iphoneWorkspaceTabs.querySelectorAll("[data-iphone-source]").forEach((tab) => tab.classList.toggle("active", tab === button));
          renderFileBridge(state.iphoneFiles, state.iphoneUploadDir);
          if (state.iphoneWorkspace.source === "exports") {
            loadIphoneExports().catch((error) => appendPaneLine(el.activityPane, "iphone/exports/error", { error: error.message }));
          }
        });
      });
    }
    if (el.iphoneWorkspaceSearch) {
      el.iphoneWorkspaceSearch.addEventListener("input", () => {
        state.iphoneWorkspace.search = el.iphoneWorkspaceSearch.value || "";
        renderWorkspaceRows(state.iphoneFiles);
      });
    }
    el.threadSearch.addEventListener("input", debounce(() => loadThreads().catch(() => {}), 250));
    if (el.iphoneFileInput) {
      el.iphoneFileInput.addEventListener("change", async () => {
        try {
          await uploadIphoneFiles(el.iphoneFileInput.files, "web-file-picker");
        } catch (error) {
          appendPaneLine(el.activityPane, "iphone/files/error", { error: error.message });
          el.iphoneFilesStatus.textContent = "Upload failed";
        } finally {
          el.iphoneFileInput.value = "";
        }
      });
    }
    if (el.iphoneDirectoryInput) {
      el.iphoneDirectoryInput.addEventListener("change", async () => {
        try {
          await uploadIphoneFiles(el.iphoneDirectoryInput.files, "web-directory-picker");
        } catch (error) {
          appendPaneLine(el.activityPane, "iphone/files/error", { error: error.message });
          el.iphoneFilesStatus.textContent = "Upload failed";
        } finally {
          el.iphoneDirectoryInput.value = "";
        }
      });
    }

    document.querySelectorAll("[data-tab]").forEach((button) => {
      button.addEventListener("click", () => {
        document.querySelectorAll("[data-tab]").forEach((item) => item.classList.toggle("active", item === button));
        document.querySelectorAll(".pane-content").forEach((pane) => pane.classList.remove("active"));
        document.getElementById(`${button.dataset.tab}Pane`).classList.add("active");
        if (button.dataset.tab === "iphoneops") {
          loadIphoneOps().catch((error) => {
            setIphoneOpsStatus("Check failed");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/status-error", { error: error.message });
          });
        }
      });
    });

    document.querySelectorAll("[data-action]").forEach((button) => {
      button.addEventListener("click", () => {
        const action = button.dataset.action;
        if (action === "toggle-threads") {
          el.threadRail.classList.toggle("open");
        }
        if (action === "toggle-detail") {
          el.detailPane.classList.toggle("open");
        }
        if (action === "new-thread") {
          state.activeThreadId = "";
          state.activeTurnId = "";
          el.threadTitle.textContent = "New Codex thread";
          el.transcript.replaceChildren();
          appendMessage("system", "Ready for a new local Codex task.", "system");
          closeMobilePanels();
        }
        if (action === "refresh") {
          loadStatus().then(loadThreads).catch((error) => setStatus(error.message, "bad"));
        }
        if (action === "probe-internet") {
          loadAccess(true).catch((error) => {
            el.internetStatus.textContent = "Check failed";
            appendPaneLine(el.activityPane, "internet/error", { error: error.message });
          });
        }
        if (action === "upload-files" && el.iphoneFileInput) {
          if (!requestNativeUpload("files")) {
            el.iphoneFileInput.click();
          }
        }
        if (action === "upload-folder") {
          updateFilePickerCapabilities();
          if (el.uploadFolderButton && el.uploadFolderButton.hidden) {
            return;
          }
          if (!requestNativeUpload("folder")) {
            (el.iphoneDirectoryInput || el.iphoneFileInput).click();
          }
        }
        if (action === "sync-granted-files") {
          requestNativeGrantSync();
        }
        if (action === "workspace-preview") {
          const item = selectedWorkspaceItems()[0];
          if (!item) {
            setWorkspacePreview("No file selected", "Select a received file to preview it, or export a phone file first.");
          } else {
            previewWorkspaceItem(item).catch((error) => {
              setWorkspacePreview(item.name || "Preview failed", error.message);
              appendPaneLine(el.activityPane, "iphone/workspace/preview-error", { error: error.message });
            });
          }
        }
        if (action === "workspace-select-visible") {
          selectVisibleWorkspaceItems();
        }
        if (action === "workspace-clear-selection") {
          clearWorkspaceSelection();
        }
        if (action === "workspace-unleash-context") {
          unleashWorkspaceContext();
        }
        if (action === "workspace-save-to-phone") {
          saveWorkspaceItemsToPhone().catch((error) => {
            setWorkspacePreview("Save to phone failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/save-error", { error: error.message });
          });
        }
        if (action === "workspace-export-from-phone") {
          exportWorkspaceItems().catch((error) => {
            setWorkspacePreview("Export failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/export-error", { error: error.message });
          });
        }
        if (action === "workspace-refresh-all") {
          refreshEntireWorkspace().catch((error) => {
            setWorkspacePreview("Refresh all failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/refresh-all-error", { error: error.message });
          });
        }
        if (action === "workspace-edit-text") {
          insertWorkspacePrompt("Edit, analyze, or summarize the selected iPhone text files, then write results back to an iPhone grant or app documents when requested.");
        }
        if (action === "workspace-move") {
          moveWorkspaceItem().catch((error) => {
            setWorkspacePreview("Move failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/move-error", { error: error.message });
          });
        }
        if (action === "workspace-delete") {
          deleteWorkspaceItems().catch((error) => {
            setWorkspacePreview("Delete failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/delete-error", { error: error.message });
          });
        }
        if (action === "workspace-refresh-grants") {
          refreshGrantedWorkspace().catch((error) => {
            setWorkspacePreview("Grant refresh failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/refresh-grants-error", { error: error.message });
          });
        }
        if (action === "workspace-sync-grant") {
          syncWorkspaceGrant().catch((error) => {
            setWorkspacePreview("Grant sync failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/sync-error", { error: error.message });
          });
        }
        if (action === "workspace-refresh-app-documents") {
          refreshAppDocumentsWorkspace().catch((error) => {
            setWorkspacePreview("App documents refresh failed", error.message);
            appendPaneLine(el.activityPane, "iphone/workspace/app-documents-error", { error: error.message });
          });
        }
        if (action === "enqueue-iphone-command") {
          enqueueIphoneCommand().catch((error) => {
            el.iphoneCommandStatus.textContent = "Queue failed";
            appendPaneLine(el.activityPane, "iphone/native-command/queue-error", { error: error.message });
          });
        }
        if (action === "enqueue-iphone-snapshot") {
          enqueueIphoneSnapshot().catch((error) => {
            el.iphoneCommandStatus.textContent = "Snapshot failed";
            appendPaneLine(el.activityPane, "iphone/native-command/preset-error", { error: error.message });
          });
        }
        if (action === "enqueue-iphone-sweep") {
          enqueueIphoneSweep().catch((error) => {
            el.iphoneCommandStatus.textContent = "Sweep failed";
            appendPaneLine(el.activityPane, "iphone/native-command/batch-error", { error: error.message });
          });
        }
        if (action === "refresh-iphone-commands") {
          loadIphoneCommands().catch((error) => appendPaneLine(el.activityPane, "iphone/native-command/refresh-error", { error: error.message }));
        }
        if (action === "capture-camera") {
          requestNativePhoneSurface("camera", "Opening camera");
        }
        if (action === "video-capture") {
          requestNativePhoneSurface("video", "Opening video");
        }
        if (action === "document-scan") {
          requestNativePhoneSurface("document-scan", "Opening scanner");
        }
        if (action === "photo-library") {
          requestNativePhoneSurface("photos", "Opening photos");
        }
        if (action === "photos-library-export") {
          requestNativePhoneSurface("photos-library", "Cataloging photos");
        }
        if (action === "photos-export") {
          requestNativePhoneSurface("photos-export", "Exporting photos", { payload: { limit: 10 } });
        }
        if (action === "clipboard-import") {
          requestNativePhoneSurface("clipboard", "Reading clipboard");
        }
        if (action === "device-profile") {
          requestNativePhoneSurface("device-profile", "Reading device");
        }
        if (action === "location-import") {
          requestNativePhoneSurface("location", "Reading location");
        }
        if (action === "contacts-import") {
          requestNativePhoneSurface("contacts", "Opening contacts");
        }
        if (action === "contacts-all-export") {
          requestNativePhoneSurface("contacts-all", "Exporting contacts");
        }
        if (action === "microphone-capture") {
          requestNativePhoneSurface("microphone", "Recording audio");
        }
        if (action === "media-library") {
          requestNativePhoneSurface("media-library", "Reading media");
        }
        if (action === "bluetooth-scan") {
          requestNativePhoneSurface("bluetooth-scan", "Scanning Bluetooth", { payload: { duration_seconds: 8 } });
        }
        if (action === "local-network-scan") {
          requestNativePhoneSurface("local-network-scan", "Scanning LAN", { payload: { ports: [80, 443, 22, 5000, 5055], timeout_ms: 1200, max_hosts: 64 } });
        }
        if (action === "sensors-capture") {
          requestNativePhoneSurface("sensors", "Reading sensors");
        }
        if (action === "calendar-export") {
          requestNativePhoneSurface("calendar", "Reading calendar");
        }
        if (action === "reminders-export") {
          requestNativePhoneSurface("reminders", "Reading reminders");
        }
        if (action === "torch-toggle") {
          requestNativePhoneSurface("torch-toggle", "Toggling torch");
        }
        if (action === "brightness-toggle") {
          requestNativePhoneSurface("brightness-toggle", "Toggling brightness");
        }
        if (action === "keep-awake-toggle") {
          requestNativePhoneSurface("keep-awake-toggle", "Toggling awake");
        }
        if (action === "reveal-iphone-files") {
          revealIphoneUploads().catch((error) => appendPaneLine(el.activityPane, "iphone/files/reveal-error", { error: error.message }));
        }
        if (action === "use-iphone-files") {
          insertIphoneFilesPrompt();
        }
        if (action === "host-fs-list") {
          loadHostFs().catch((error) => hostFsError("host/files/list-error", error));
        }
        if (action === "host-fs-read") {
          readHostFs().catch((error) => hostFsError("host/files/read-error", error));
        }
        if (action === "host-fs-download") {
          downloadHostFs().catch((error) => hostFsError("host/files/download-error", error));
        }
        if (action === "host-fs-write") {
          writeHostFs(false).catch((error) => hostFsError("host/files/write-error", error));
        }
        if (action === "host-fs-append") {
          writeHostFs(true).catch((error) => hostFsError("host/files/append-error", error));
        }
        if (action === "host-fs-mkdir") {
          mkdirHostFs().catch((error) => hostFsError("host/files/mkdir-error", error));
        }
        if (action === "host-fs-copy") {
          copyOrMoveHostFs(false).catch((error) => hostFsError("host/files/copy-error", error));
        }
        if (action === "host-fs-move") {
          copyOrMoveHostFs(true).catch((error) => hostFsError("host/files/move-error", error));
        }
        if (action === "host-fs-delete") {
          deleteHostFs().catch((error) => hostFsError("host/files/delete-error", error));
        }
        if (action === "host-shell-run") {
          runHostShell().catch((error) => {
            setHostShellStatus("Shell error");
            appendPaneLine(el.terminalEventList || el.terminalPane, "host/shell-error", { error: error.message });
          });
        }
        if (action === "host-shell-clear") {
          clearHostShell();
        }
        if (action === "iphone-ops-status") {
          loadIphoneOps().catch((error) => {
            setIphoneOpsStatus("Check failed");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/status-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-preflight") {
          runIphoneOps("/api/iphone/ops/preflight", "iphone/ops/preflight").catch((error) => {
            setIphoneOpsStatus("Preflight error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/preflight-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-save") {
          runIphoneOps("/api/iphone/ops/config", "iphone/ops/config").catch((error) => {
            setIphoneOpsStatus("Save error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/config-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-signing") {
          runIphoneOps("/api/iphone/ops/signing", "iphone/ops/signing").catch((error) => {
            setIphoneOpsStatus("Signing error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/signing-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-diagnose") {
          runIphoneOps("/api/iphone/ops/diagnose", "iphone/ops/diagnose").catch((error) => {
            setIphoneOpsStatus("Diagnose error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/diagnose-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-recover") {
          runIphoneOps("/api/iphone/ops/recover", "iphone/ops/recover").catch((error) => {
            setIphoneOpsStatus("Recover error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/recover-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-pair") {
          runIphoneOps("/api/iphone/ops/pair", "iphone/ops/pair").catch((error) => {
            setIphoneOpsStatus("Pair error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/pair-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-watch") {
          runIphoneOps("/api/iphone/ops/watch", "iphone/ops/watch").catch((error) => {
            setIphoneOpsStatus("Watch error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/watch-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-watch-stop") {
          runIphoneOps("/api/iphone/ops/watch/stop", "iphone/ops/watch-stop").catch((error) => {
            setIphoneOpsStatus("Stop error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/watch-stop-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-install") {
          runIphoneOps("/api/iphone/ops/install", "iphone/ops/install").catch((error) => {
            setIphoneOpsStatus("Install error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/install-error", { error: error.message });
          });
        }
        if (action === "iphone-ops-launch") {
          runIphoneOps("/api/iphone/ops/launch", "iphone/ops/launch").catch((error) => {
            setIphoneOpsStatus("Launch error");
            if (el.iphoneOpsOutput) {
              el.iphoneOpsOutput.textContent = error.message;
            }
            appendPaneLine(el.activityPane, "iphone/ops/launch-error", { error: error.message });
          });
        }
      });
    });

    window.addEventListener("pageshow", () => {
      updateViewportMetrics();
      updateFilePickerCapabilities();
      startPhoneHeartbeat();
      sendPhoneHeartbeat();
      if (!state.eventSource || state.eventSource.readyState === EventSource.CLOSED) {
        connectEvents();
      }
    });

    document.addEventListener("visibilitychange", () => {
      if (document.hidden) {
        return;
      }
      updateViewportMetrics();
      updateFilePickerCapabilities();
      startNativeCommandPolling();
      startPhoneHeartbeat();
      sendPhoneHeartbeat();
      loadAccess(false).catch((error) => appendPaneLine(el.activityPane, "resume/error", { error: error.message }));
      if (!state.eventSource || state.eventSource.readyState === EventSource.CLOSED) {
        connectEvents();
      }
    });
  }

  function debounce(callback, delay) {
    let timer = 0;
    return (...args) => {
      window.clearTimeout(timer);
      timer = window.setTimeout(() => callback(...args), delay);
    };
  }

  async function boot() {
    registerServiceWorker();
    bindEvents();
    if (el.hostFsPath && !el.hostFsPath.value) {
      el.hostFsPath.value = config.defaultCwd || "/";
    }
    if (el.hostShellCwd && !el.hostShellCwd.value) {
      el.hostShellCwd.value = config.defaultCwd || "/";
    }
    showPaired(true);
    el.composer.hidden = true;
    appendMessage("system", "Ready for a new local Codex task.", "system");
    let statusLoaded = false;
    const shareResult = readShareResultFromLocation();
    if (!authRequired()) {
      state.token = "";
      clearStoredToken();
      clearTokenFromLocation();
    } else if (config.bootstrapToken) {
      el.pairToken.value = config.bootstrapToken;
      try {
        await pair(config.bootstrapToken);
        clearTokenFromLocation();
      } catch (error) {
        setStatus(error.message, "bad");
      }
    } else if (state.token) {
      try {
        await pair(state.token);
      } catch (_error) {
        clearStoredToken();
        state.token = "";
      }
    }
    if (!state.token) {
      try {
        await loadStatus();
        statusLoaded = true;
        showPaired(true);
      } catch (_error) {
        showPaired(false);
      }
    }
    if (state.token || statusLoaded || !authRequired()) {
      showPaired(true);
      if (!statusLoaded) {
        await loadStatus().catch((error) => setStatus(error.message, "bad"));
      }
      connectEvents();
      startPhoneHeartbeat();
      await loadThreads().catch((error) => appendPaneLine(el.activityPane, "threads/error", { error: error.message }));
      await loadHostFs(config.defaultCwd || "/").catch((error) => hostFsError("host/files/list-error", error));
    }
    handleShareResult(shareResult);
    autosizePrompt();
  }

  boot().catch((error) => setStatus(error.message, "bad"));
})();
