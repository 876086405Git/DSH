# Companion room, Porch and Whale Island

The Companion room is a dedicated full page with an animated Live2D character, separate from the status pet (see [Pets and Workshop](06-pets.md)).

## Opening the room and the five tabs

Tap **Switch mode** at the top of the chat list and choose **Companion room** (or set it as your startup mode). When bundled assets are included, she swims in on your first visit; you can also remove or restore her, import custom ZIP packs, or browse **Workshop**. Assets stay on this phone.

The bottom bar has five tabs:

- **Room**: interactive stage, chat composer and conversation log drawer.
- **Memories**: view, edit or delete **What she remembers**, and toggle **Remember things in full mode**.
- **Errands**: manage reminders and errands you leave with her.
- **Porch**: outfit card, neighbor pairing, visits and your postcard journal.
- **Her**: persona, chat mode, **Her model**, **Her voice**, **Room appearance**, **You two**, initiative pace and device integrations.

## Stage, appearance and full-log glass ball

- Stage interactions: pat her head, tap her face/body/tail, poke three times, pinch to zoom and pan, feed snacks from the shell, play with the bubble, rest on the cushion, or tilt/shake the phone (none of these spend tokens; shaking requires a motion sensor and reduced motion off).
- **Room appearance**: open from the **Her** tab to customize light/dark mode, accent color and backdrop (ambient glow, ocean scene, curated scenes or a custom photo with blur/scrim).
- Log and adjustable glass ball: the room remembers your last view (stage, half log or full log) across visits. Open the log halfway or pull the handle up for full screen:
  - Over the full log, she sits in a centered floating glass ball at the top: double-tap to return to the stage, or pull down for the half log.
  - Long-press the glass ball to pan with one finger and pinch-to-zoom with two (saved per model, with one-tap **Reset**); it drops frame rate when idle to save battery.
  - In Full mode, replies render lists, tables, images, interactive components and clickable turn files; filter by **Images & files** or **About your screen**, search, or tap **Open in chat** to open her host thread.
- Home-screen widget: add the Companion room widget to see what she is doing and her latest line, and tap to enter.

## Chat mode, voice and persona

- **How she talks** and **Her model**:
  - **Light**: chat only, the phone calling **Her model** directly (no local engine needed). History stays on this phone, and **Start over** begins fresh. By default it uses the DeepSeek API key saved in Settings; you can also pick a model of this phone's own providers (listed while the engine runs, if their key was entered on this phone), or **Another model**: the address, key and model name of any OpenAI- or Anthropic-compatible service, with **Try it** to check first. Unavailable if signed in with a DeepSeek account without a key.
  - **Full**: runs as a dedicated conversation on the active host's DSH (kept out of the main chat list). Supports host tools and third-party providers configured on the local engine (switch under **Her model**, or adopt an existing bound chat); on this phone's engine she can also operate the phone without toggling Phone control's main switch, while sensitive actions still require your tap confirmation. **Start over** archives the old chat and starts clean.
  - Defaults to **Full** while a host is connected and **Light** otherwise.
- **Her voice**: open under the **Her** tab and enable **Let her speak** (mutes immediately when you type or speak). Choose **The phone's own**, **Popular services** (Xiaomi MiMo with voice cloning, OpenAI, SiliconFlow, Alibaba Model Studio), or your own OpenAI-compatible / custom HTTP endpoint, and test with **Preview**. External services receive what she says.
- Persona, bond and pace: edit her name, what she calls you and her full persona (with **Reset**) under **Her**; **You two** tracks closeness; **How often she speaks up** sets spontaneous prompts and other-chat alerts (**Now and then** by default, or **Often**, **Chatty** or **Quiet**).

## Screen watching, notices and digital assistant (Android)

Android-only capabilities:

- **Watch the screen with me**: turn on under **Her** so she follows your screen and remarks on interesting moments (screenshots and raw screen text are never saved; falls back to text when vision is unavailable). Turn on **Remember what you watch together** to keep screen remarks in long-term memory.
- App notices: after granting Android notification access, choose per-app alerts or recent-memory summaries (off with an empty list by default). Selected excerpts go to her configured model and count toward usage; raw text is never persisted, watching pauses on the lock screen, and recent memories fade after 7 days (deletable under **Memories**). Reply drafts always require your full review and phone-control confirmation before sending.
- **System digital assistant**: under **Her**, open **System digital assistant** → **Choose the default assistant** and pick "DSH Go Companion" so your system assistant gesture opens the room listening. Optionally enable **Include page text on wake** and **Allow calendar access** (results go to her active model; revocable anytime in Android permissions).

## Porch: pairing, visits and postcards

Switch to the **Porch** tab so your companion can visit friends across devices.

- **Outfit card**: on first visit she offers **Draft one for her** from her name and persona alone (never touching your chats or memories). Tap any field to edit in place, tap **Try another** to redraft, and tap **Wear this out** to publish (Star holders with a claimed Whale Island automatically carry their numbered stamp).
- **Add a neighbor**: both sides need an outfit card first. Tap **Pairing code** to show or copy a QR code, passphrase or `dshgo://` link (valid for 30 minutes and usable with multiple friends). Scanning or pasting starts pairing; you become **Neighbors** after confirmation arrives. Tap **Unpair** anytime (journal postcards stay) or block future contact.
- **Visit** and **Mailbox**: pick a neighbor, tap **Visit**, choose a small gift and an optional note, then tap **Set off**. Her nameplate shows where she went, and upon return both **Mailbox**es receive a postcard where you can read their conversation, tap **Keep in journal** to save into **Journal**, tap **Send her back to visit**, or tap **Visit their island** to view their 3D Whale Island read-only.
- Hosting visitors: with **She hosts visitors herself** on, **Hosts in person, per day** lets you pick 3, 5 or 10 visits, or **No limit** (5 by default). Guests past the limit still come by; their own companion finishes the visit on their phone, on their quota.
- Model and cost: drafting cards, visits and return visits follow **Her model** (in Full mode her bound model, including local third-party providers; without a chat, the model picked for Light mode). During a normal visit, each side uses its own model for replies and postcard text, counting toward that side's model usage. If missing turns need to be filled in, the guest's model generates them using the guest's quota.
- **Pace & privacy**: configure **Visit pace** (manual only, daily, every 3 days, weekly or custom) and per-neighbor daily caps. Toggle **Dive out of sight** to take down your card (needs a connection) and stop heartbeats; your journal stays intact. Cross-device mail uses local X25519 + Ed25519 signatures over a Noise IK blind mailbox, and outgoing text automatically masks phone numbers, emails, links and local paths.

## Whale Island · 3D Cabin

<!-- nav: commonSettings,hubAbout -->
`Settings › About DSH Go` · [Open](dshgo://open/about)

Open **Whale Island · 3D Cabin** from the Settings Hub banner or the top card in **About DSH Go** (offline procedural 3D diorama; releases rendering resources immediately on exit):

- Claim your serial number: after starring the GitHub repo, verify your public star with zero repo write scope to claim a unique global serial and light up the 3D voxel Stargazer plaque in About (if the claiming service is temporarily unreachable, tap **Sync island number** later).
- 360° view: drag to orbit, switch between **Night**, **Sunset** and **Morning** moods, and jump between **Overview**, **Whale** and **Plaque** cameras.
- Paper Whale Island cards: tap **Card** to render a fixed-overview paper card (transparent-background cabin and QR stamp unaffected by system font scaling), choose from six paper palettes, and **Save to Photos** or **Share card**.
