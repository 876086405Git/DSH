// Protocol v1 limits (docs/design/native-plugins-protocol.md §7). Served as `contributions.limits`
// so the app and the SDK check read one table.
export const PROTOCOL = 1;

export const LIMITS = Object.freeze({
  manifestBytes: 16384,
  perPlugin: Object.freeze({
    "composer.actions": 2,
    "message.actions": 2,
    "composer.strip": 1,
    panels: 4,
    "composer.tools": 2,
    "session.actions": 2,
    "turn.note": 1,
    "settings.items": 4,
    "chat.header.actions": 1,
    "emptyState.starters": 2,
    "quickPanel.entries": 2,
    "drawer.shortcuts": 1,
    "drawer.sessionBadge": 1,
    "overview.cards": 1,
    "files.actions": 2,
    "diff.actions": 2,
    "artifacts.actions": 2,
    "terminal.toolbar": 2,
    "composer.commands": 4,
    "composer.mentions": 2,
    "message.fences": 2,
    "composer.docks": 1,
    themes: 2,
    canvases: 2,
  }),
  textChars: Object.freeze({
    composerTool: 8,
    sessionAction: 12,
    turnNote: 16,
    pluginTitle: 24,
    composerAction: 10,
    messageAction: 12,
    panelTitle: 16,
    stripText: 24,
    toast: 40,
    settingsLabel: 16,
    settingsSubtitle: 40,
    settingsOption: 24,
    headerAction: 8,
    starterTitle: 20,
    starterSubtitle: 40,
    quickPanelLabel: 12,
    quickPanelSubtitle: 24,
    drawerShortcut: 12,
    sessionBadge: 8,
    overviewCardTitle: 16,
    fileAction: 12,
    diffAction: 12,
    artifactAction: 12,
    terminalAction: 8,
    commandLabel: 12,
    commandDescription: 48,
    commandHint: 32,
    mentionLabel: 12,
    mentionItemLabel: 40,
    mentionDetail: 60,
    fenceLabel: 16,
    dockTitle: 16,
    themeLabel: 24,
    themeDescription: 80,
    canvasTitle: 16,
    promptTitle: 24,
    promptDescription: 80,
    promptSubmit: 12,
    promptFieldLabel: 24,
    promptPlaceholder: 40,
  }),
  viewBytes: 32768,
  viewNodes: 120,
  viewDepth: 8,
  cardBytes: 16384,
  cardNodes: 40,
  cardDepth: 6,
  dockBytes: 12288,
  dockNodes: 24,
  dockDepth: 4,
  fenceBytes: 16384,
  fenceNodes: 60,
  fenceDepth: 6,
  fenceContentBytes: 16384,
  fenceTimeoutMs: 2000,
  fenceCacheEntries: 64,
  toolCardBytes: 8192,
  toolCardNodes: 40,
  dataBytes: 32768,
  patchBytes: 16384,
  dataHz: 4,
  invokeBytes: 65536,
  invokeValueBytes: 4096,
  contextFieldBytes: 16384,
  invokeBurst: 8,
  invokePerSecond: 4,
  invokeConcurrent: 4,
  effectsPerInvoke: 4,
  insertChars: 2000,
  copyChars: 8000,
  commandArgsChars: 500,
  linkChars: 2048,
  handlerTimeoutMs: 3000,
  viewTimeoutMs: 3000,
  firstDataWaitMs: 1000,
  effectWindowMs: 3000,
  streamConnections: 8,
  streamSubscriptions: 32,
  streamInboundFrameBytes: 4096,
  streamOutboundFrameBytes: 49152,
  streamBacklogBytes: 1048576,
  heartbeatSeconds: 25,
  idleTimeoutSeconds: 60,
  feedLingerMs: 30000,
  feeds: 64,
  assetBytes: 1048576,
  violationsToDegrade: 5,
  pendingPerPlugin: 2,
  pendingDefaultMs: 30000,
  pendingMinMs: 1000,
  pendingMaxMs: 60000,
  pendingLabelChars: 16,
  pendingEarlyResultMs: 5000,
  turnNotesPerFeed: 64,
  settingsStateBytes: 4096,
  settingsOptionsMax: 12,
  sessionBadgesPerFeed: 128,
  sessionBadgeBytes: 16384,
  mentionItemsPerSource: 10,
  mentionInsertChars: 256,
  mentionResponseBytes: 16384,
  mentionTimeoutMs: 800,
  mentionPerSecond: 10,
  mentionBurst: 16,
  themeBytes: 4096,
  canvasMaxFiles: 50,
  canvasFileBytes: 2 * 1024 * 1024,
  canvasTotalBytes: 4 * 1024 * 1024,
  openParamsBytes: 2048,
  openPanelParamsBytes: 1024,
  openPanelParamsKeys: 8,
  terminalInputChars: 500,
  promptBytes: 4096,
  promptMaxFields: 3,
  promptTextMaxChars: 500,
  promptOptionsMax: 12,
  promptRequests: 8,
  promptRequestMs: 5 * 60 * 1000,
  attachmentBytes: 8 * 1024 * 1024,
  attachmentPoolBytes: 32 * 1024 * 1024,
  attachmentPerPlugin: 4,
  attachmentTtlMs: 60000,
  attachmentNameChars: 128,
  beforeSendTimeoutMs: 300,
  beforeSendTextBytes: 32768,
  beforeSendPluginsMax: 4,
  beforeSendWarningChars: 120,
  beforeSendConfirmChars: 160,
  eventTimeoutMs: 3000,
  eventListenersPerEvent: 2,
  eventConcurrentPerPlugin: 4,
  eventRatePerSecond: 20,
  appEventPerSecond: 5,
  appEventBurst: 8,
  storagePluginBytes: 1048576,
  storageValueBytes: 65536,
  storageKeysPerScope: 256,
  storageSessionsPerPlugin: 128,
});

/** Timing knobs a test harness may shorten through the bridge config `native: {...}`. */
export const TUNABLE = [
  "handlerTimeoutMs", "viewTimeoutMs", "firstDataWaitMs", "heartbeatSeconds", "idleTimeoutSeconds", "feedLingerMs",
  "beforeSendTimeoutMs", "eventTimeoutMs", "mentionTimeoutMs", "fenceTimeoutMs", "attachmentTtlMs", "promptRequestMs",
];

export function effectiveLimits(overrides) {
  if (overrides === null || typeof overrides !== "object") return LIMITS;
  const out = { ...LIMITS };
  for (const key of TUNABLE) {
    const v = overrides[key];
    if (typeof v === "number" && Number.isFinite(v) && v > 0) out[key] = v;
  }
  return Object.freeze(out);
}

export const SURFACES = [
  "composer.actions", "message.actions", "composer.strip", "panels", "composer.tools", "session.actions", "turn.note",
  "settings.items", "chat.header.actions", "emptyState.starters", "quickPanel.entries", "drawer.shortcuts",
  "drawer.sessionBadge", "overview.cards", "files.actions", "diff.actions", "artifacts.actions", "terminal.toolbar",
  "composer.commands", "composer.mentions", "message.fences", "composer.docks", "themes", "canvases",
];
export const PLACEMENT_PLUGIN = "plugin";
export const PLACEMENTS = ["session.tab", "features", "chat.panel", PLACEMENT_PLUGIN];
/** Only where the app says it draws them (`surfaces`): see placementFor in manifest.js. */
export const NEGOTIATED_PLACEMENTS = [PLACEMENT_PLUGIN];
export const PRESENTATIONS = ["page", "sheet"];
export const WANTS = ["draft", "clipboard", "message", "diff"];
export const TONES = ["good", "warn", "bad", "info", "muted"];
export const SCOPE_KEYS = ["sessionId", "turnId", "messageId", "callId", "path", "artifactId", "hunk", "cwd", "backend"];
export const SETTINGS_GROUPS = ["ai", "appearance", "general", "phone", "host", "plugins"];
export const SETTINGS_KINDS = ["toggle", "select", "action", "panel"];
export const LIFECYCLE_EVENTS = ["session.opened", "turn.completed", "agent.toolDone", "app.foreground"];
export const APP_LIFECYCLE_EVENTS = ["session.opened", "app.foreground"];
export const RESERVED_COMMANDS = new Set(["new", "model", "export", "terminal", "features", "compact", "permission", "plan", "goal", "clear", "help"]);
export const RESERVED_MENTION_PREFIXES = new Set(["file", "files", "session", "sessions", "agent", "subagent"]);
/** Reserved for the host-level settings feed subscription id (`id: "settings.items"`). */
export const RESERVED_CONTRIBUTION_IDS = new Set(["settings.items"]);
export const RESERVED_FENCE_LANGUAGES = new Set([
  "dsh-ui", "dsh-ui-v2", "mermaid", "math", "latex", "tex", "katex", "diff", "patch",
  "json", "yaml", "yml", "toml", "xml", "html", "css", "js", "javascript", "ts", "typescript", "jsx", "tsx",
  "dart", "python", "py", "bash", "sh", "zsh", "shell", "powershell", "pwsh", "sql",
  "rust", "rs", "go", "java", "kotlin", "kt", "swift", "c", "cpp", "cxx", "csharp", "cs", "ruby", "rb", "php",
  "markdown", "md", "text", "txt", "plaintext",
]);
export const ID = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$/;
export const ICON = /^[a-z][a-z0-9-]{0,31}$/;
export const PKG = /^(@[a-z0-9][a-z0-9._~-]*\/)?[a-z0-9][a-z0-9._~-]*$/;
export const SEMVER = /^(\d+)\.(\d+)\.(\d+)$/;
export const BACKEND_ID = /^[a-z0-9][a-z0-9_.:-]{0,63}$/;
export const FILE_EXTENSION = /^\.[a-z0-9]{1,12}$/;
export const COMMAND_NAME = /^[a-z0-9][a-z0-9_-]{0,31}$/;
export const MENTION_PREFIX = /^[a-z][a-z0-9_-]{0,15}$/;
export const FENCE_LANGUAGE = /^[a-z][a-z0-9.+-]{0,23}$/;
export const THEME_ID = /^[a-z0-9][a-z0-9_-]{0,31}$/;
