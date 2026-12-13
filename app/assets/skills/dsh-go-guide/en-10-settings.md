# Settings

Tap the gear at the bottom of the chat list to open Settings; touch and hold it to search right away. The round button beside it opens All features, which ends with shortcuts to common settings. In Web mode, tap the app logo and choose **App settings**.

<!-- nav: commonSettings -->
`Settings` · [Open](dshgo://open/settings)

Settings are grouped into six areas: AI, Capabilities, Appearance, General, Hosts, and Help and about. Rows that open a page show their current state on the right.

## Search

Tap **Search settings** at the top and type a name or everyday phrase in English or Chinese ("dark", "keep alive", "don't ask", "api key"). Renamed settings match their old names too. Tap a result to jump straight to that row; when nothing matches, you can send the question to the AI in a new chat.

## Top card and Whale Island

The top card shows your DeepSeek account or API key and balance; tap it to open your account ([Open](dshgo://open/account)). The bottom line shows the local engine state and opens its page. If no local runtime is installed, you aren't signed in, and a remote host is active, the card shows that host instead.

Below the top card, **Whale Island · 3D Diorama** opens the offline 360° 3D cabin; see About DSH Go below.

## AI

- **Models** ([Open](dshgo://open/models)): manage providers and default models; see [Models and providers](02-models.md).
- **Permissions** ([Open](dshgo://open/permission)): control how chats run commands and edit files; see Permissions below.
- **Personalization** ([Open](dshgo://open/personalization)):
  - **Personal preferences** (local engine only): standing instructions for new chats; clear and save to remove them.
  - **Visual replies** (local engine only): on by default, letting the AI reply with charts (line, bar, scatter, radar, gauge, heatmap, Gantt, funnel, waterfall, box plot, candlestick and more), function plots, comparison cards and tappable options, hand you a small calculator, quiz, timer (it alerts you even with the app in the background) or checklist you can drag and tap that works out results on the spot, or build a small web app you can use right in the chat. Cards fill in while they are written, charts and tables open full screen to zoom, and a long press on a card or chart saves or shares it as a picture or copies its data. Tap **Restart now** after changing it.
  - **Agent presets** ([Open](dshgo://open/agent-presets)): pick the default working preset for new chats, or create, copy and edit presets. Coding presets such as **Standard mode** and **PTC mode** include `bash`, `run_code` and other tools; pure persona presets may carry no tools at all.

## Capabilities

- **Phone control** ([Open](dshgo://open/phone)): see [Phone control](04-phone-control.md).
- **Web search** ([Open](dshgo://open/web-search)): set the current host's search API key or switch to **New search API**.
- **Plugins** ([Open](dshgo://open/plugins)): see [Plugins](08-plugins.md); some plugins add rows below.
- **Images and video** ([Open](dshgo://open/media)): manage the current host's media providers, API keys and default models. Image and video services for the same provider and origin can share one key (consumers are listed in details). Enter the API root URL rather than a full generation endpoint; changing origin or reusing a key across origins asks for confirmation. **Check saved configuration** validates local settings only and does not check keys, balance or model permissions online. If the plugin is missing, tap **Install on this host**; see [Chat](01-chat.md) for usage.

## Appearance

- **Theme** ([Open](dshgo://open/appearance)), **Chat text size** and **Collapse steps when done**: see [Appearance](09-appearance.md).
- **Pets** ([Open](dshgo://open/pets)): status pets, the companion room and the Workshop; see [Pets](06-pets.md).

## General

- **Interface** ([Open](dshgo://open/interface)):
  - **Simple mode**: at the top of Interface settings to put away features you don't use; see below.
  - **Mode** and home: set **Open on launch** (Work, Companion or Tavern), choose **Native** or **Web** as home, and adjust DSH Web options; see [Web mode](05-web.md).
  - Chat and shortcuts: toggle new-chat **Chat suggestions**, **Send with hardware Enter**, **Table tint**, and configure **Swipe-left shortcuts** (see [Chat](01-chat.md)).
  - **Sounds & haptics**: **Haptic feedback**, **Haptics while replying**, **UI sounds** and **Launch sound** are all on by default. Completion, approval prompts, questions and errors each have distinct rhythms and cues. Sounds follow media volume on Android and ringer volume on iPhone, and stay silent on silent or vibrate. Turning off system touch vibration usually turns off app haptics too.
- **Language**: **System**, **简体中文** or **English**.
- **Notifications** ([Open](dshgo://open/notifications)): turn on **Allow notifications**, then choose **Turn complete**, **Error or stopped**, **Needs approval**, **Questions for you** and **Show live activity** (progress in the status bar or system island). Remote-host alerts require the app running and connected; sound, banners and lock-screen visibility are managed in system settings.
- **Voice** ([Open](dshgo://open/voice)): choose the **Reading voice** ([Open](dshgo://open/voice-reading), shared by read-aloud, the companion room and voice calls), speech recognition mode (**Automatic**, **DeepSeek**, **System**, **Voice model** or **Another cloud service**), offline voice model downloads, and voice-call options (**Call background**, **Interrupt by speaking**, **Pause before she answers**, **Spoken answers**, **Speakerphone by default**, **Thinking sound** and **Keep call in background**). On iPhone, voice input uses the system recognizer with no local model downloads or live PCM captions yet; voice-call recognition requires a DeepSeek account, API key or cloud recognizer, and background calls stay on by default.
- **Performance** ([Open](dshgo://open/performance)): choose **Auto**, **Full** or **Light**, adjust glass blur, interface motion, fluid motion and **Motion details** (when animations are on, toggle **Progressive edge blur**, **Thinking text shimmer**, **Text scramble reveal** and **Dynamic toolbar motion** individually), plus **Refresh rate** (Auto / Max / System; hidden on iPhone, where iOS manages pacing).
- **Background running** ([Open](dshgo://open/background)): see [Troubleshooting](11-faq.md). Shows when setup is still needed.
- **System permissions** ([Open](dshgo://open/system-permissions)): review the system permissions each feature uses.
- **Privacy and sharing** ([Open](dshgo://open/privacy)):
  - **My shared links** ([Open](dshgo://open/shared-links)): see [Sharing and replay](07-sharing.md).
  - **Share configuration**: select the current host's settings, plugins, Workshop items, skills and personal preferences to share as a link, QR code or file (installed Workshop items on this phone can also be shared as a setup even when no host is connected).
  - **Send anonymous usage stats** ([Open](dshgo://open/usage-stats)): on by default, off anytime; see [Troubleshooting](11-faq.md).
  - **Upload chat logs to DeepSeek**: shown when the current host provides it.

## Simple mode

<!-- nav: commonSettings,hubSettingsInterface,slimTitle -->
`Settings › Interface › Simple mode` · [Open](dshgo://open/slim-mode)

Put away what you won't use: **Companion room**, **Tavern**, **Pet**, **Whale Island card** (the one atop Settings) and **Community**. Turn one off and it leaves the drawer, Mode, Settings, All features and the tips; in a settings search, Pet and Community settings that are put away are marked **Put away in Simple mode**, and tapping one brings you back here. Its data stays, and it comes back when you turn it on.

- On first launch, after you pick **This phone** or **Remote host**, the app asks once: **Keep it simple?** **Everything** changes nothing; **Simple mode** goes on to **What won't you use?**, then **Put these away**.
- Putting the **Companion room** away also turns off **Stay with me**; her memories and chats stay. Once the room is back, turn it on again in the room if you want it.
- With both the Companion room and the Tavern put away, the drawer drops its Mode button and Web is switched on the Interface page; if the mode you open on launch is put away, the app opens in Work.

## Hosts

- **Local engine** ([Open](dshgo://open/engine)) and **Remote host** ([Open](dshgo://open/remote)): see [Engine and remote hosts](03-engine-hosts.md).
- **Engine parameters** ([Open](dshgo://open/engine-settings)): **Runtime** (**Subagent**, **Agent loop**, **Command execution**) and **Plugins** (**Plugin inventory** and plugin-specific settings).

## Help and about

- **Help**: starts a new chat asking what the app can do so the AI answers from this guide (hidden in Web mode).
- **Community** ([Open](dshgo://open/community)): user groups and the forum.
- **Diagnostics** ([Open](dshgo://open/diagnostics)): inspect the environment, export a diagnostics bundle, **Let the AI read diagnostics**, or turn on **Automatic failure analysis** (off by default); see [Troubleshooting](11-faq.md).
- **About DSH Go** ([Open](dshgo://open/about)):
  - **Whale Island · 3D Diorama** and Stargazer nameplate: the top card opens the offline 360° 3D diorama, where you can verify a GitHub star to claim a unique global serial number and export a six-palette **Whale Island card**; see [Companion room, Porch and Whale Island](19-companion.md).
  - **Version**: current version and build number in parentheses, e.g. `1.8.1 (10251234)`. Shows **Update available** on the Settings hub when a release is ready.
  - **Check for updates**:
    - Android: inspect **What’s new**, tap **Update now**, then **Install** once verified (first install requires allowing app installs), or **Skip this version**. The app closes to install while keeping chats and settings. Normal layered engine updates replace only app-managed runtime components and preserve existing apt / npm / pip tools and workspaces; only a full base-system replacement requires reinstalling software outside `/root` (see [Engine and remote hosts](03-engine-hosts.md)). Builds with a different signature (such as test packages) cannot update in place and require uninstalling first, which erases chats, local runtime and settings.
    - **Installation route** (Android): besides normal installation, you can choose Shizuku or local ADB (same-signer, higher-build updates for this app only, with native confirmation; no root, no Phone control required, and no automatic retry on failure). If the system blocks installs, use **Save the package** in the update window to export the APK to Downloads/DSH-Go and re-sign it manually; re-signed packages break future official in-app updates, so prefer Shizuku or local ADB when available.
    - iOS: no in-app APK self-update; install new releases through your iOS distribution channel.
  - **Check automatically**: on by default, checking on launch or resume at most once per 24 hours after a successful check; skipped versions aren't offered again and nothing installs automatically.
  - **Star DSH Go on GitHub** and **Open-source licenses**.

## Permissions

<!-- nav: commonSettings,featuresPermissions -->
`Settings › Permissions` · [Open](dshgo://open/permission)

- **Current chat**: shown when a chat is open; changes that chat only.
- **Default for new chats**: **Read only**, **Workspace write** or **Full access**. Selecting **Full access** asks **Turn on Full access?** first; on the local engine, native new chats and automations run commands and edit files without asking (remote hosts, Web mode, Safe mode and existing chats aren't affected). Switching back leaves already-created chats unchanged.
- **Access phone files** (local engine only): grants storage access so phone files appear under `/sdcard` in Linux for the AI to read and write. Toggling restarts a running engine and interrupts active replies.
- **Phone control confirmation**: opens **Confirmation** on the Phone control page; see [Phone control](04-phone-control.md).
