# Pets

Pick a pet to keep you company in chats. When a turn finishes, fails, or waits for your approval or answer, it pops up a bubble. It can also float outside the app.

## Choose a pet

<!-- nav: commonSettings,botsPets -->
`Settings › Pets` · [Open](dshgo://open/pets)

Tap **Pets** in the Appearance group of Settings, or touch and hold the pet in a chat and choose **Pet settings**. Choose a pet first; the other settings appear below it.

- Choose **Deepy**, **Whale girl**, **Pink fish** or **None**.
- **Size**: **Small**, **Standard** or **Large**. Standard by default. If a pet looks too small or too big, choose **Custom** and drag the slider to 50–300% of Standard; the preview above follows, and it saves when you let go.
- **Quiet mode**: animations only, no bubbles.

The pet, size and Quiet mode apply both in and outside the app.

## In chats

- The pet sits above the composer; drag it left or right to move it.
- Tap a bubble to jump to its chat; swipe up to dismiss it.
- Touch and hold the pet for **Change pet**, **Hide for 1 hour** and **Pet settings**. While it's hidden, **Show now** appears on the pet page.

## Show outside the app (Android)

1. On the pet page, turn on **Show outside the app** (off by default).
2. Allow "Display over other apps" when asked. If phone control's accessibility service is on, no extra permission is needed. Without permission, the switch turns itself off and shows **Not allowed**.
3. Under **When to show**, choose **When active** (default) or **Always**. When active: shows while a reply is running, a bubble is up, or there was activity in the last 5 minutes.

The floating pet hides while the app is in the foreground and during phone control tasks.

Floating pet: tap to play with it, tap twice to open the chat that needs you most (approvals and questions first); drag it and it snaps to the edge and stays there; drag it onto the × or touch and hold and choose **Hide for today** to hide it for the day. Tap **Restore** on the pet page to bring it back.

The floating window can show the companion from the Companion room instead: with **Show outside the app** on, choose **Room companion** under **Show in the floating window** (**Pixel pet** by default; if you gave her a name, the option shows it). You need a character in the Companion room first; until then the option can't be chosen. She uses more battery than the pixel pet, and stops when the screen is off or the window is hidden. If this phone can't show her, the window goes back to the pixel pet. Once she is chosen, **Framing** below offers **Full body** or **Half body**.

While she is in the floating window, one tap plays with her: her head, face and body each get a different reaction, and her eyes go to where you tapped. Tapping twice opens the chat, and dragging and touch and hold work as they do for the pixel pet.

On Android 13 and later, if the switch still won't turn on after visiting system settings, **Switch disabled** appears on the pet page. Tap it for brand-specific steps to **Allow restricted settings**.

## Pet picture in picture on iPhone

Under [Phone control settings](dshgo://open/phone), pet picture in picture is optional and off by default; phone control does not require PiP or a selected pet. When enabled, iOS displays its standard PiP window and may still suspend background work. The window currently supports the pixel pet only; the Companion room's WebView character is available inside the app, not in PiP. The Android overlay permission, action wheel and screenshot question below do not apply on iPhone.

## Action wheel and screenshot questions (Android)

Touch and hold the floating pet. A fan of round buttons opens toward the inside of the screen, each with its name on the outer side. Keep your finger down and slide toward an action: it grows and its name is highlighted; release to choose it. Slide back onto the pet or outside the fan before releasing to cancel. If you release without sliding, the fan stays open: tap an action, or tap anywhere else to close it. The fan mirrors at the opposite screen edge; tapping and ordinary dragging are unchanged. Small screens or large fonts use a scrollable list when the fan will not fit; release without sliding, then scroll and tap.

Choose **Screenshot & ask DSH-Go** to hide the pet and wheel, capture the current screen and automatically return to the app with the image as a pending attachment in a new chat. Type your question, then tap Send. Nothing is sent to AI automatically, and the previous conversation's draft is not overwritten. Existing text and attachments in the new-chat draft are kept; attachment limits are reported if the image cannot be added.

Capture requires Android 11 or later and phone control's accessibility service to be enabled. Overlay permission alone is not enough. Pages protected against screenshots are not bypassed. The image uses only the app's private temporary cache, which is removed once read into the draft; it is not saved to the gallery. If a phone blocks opening the app from the background, tap the notification to continue.

## Quick ask, bubble decisions and voice (Android floating window)

Long-press the floating pet and choose Quick ask to open its input bar. The target line names the conversation and host; switch to a new conversation if needed. Messages go through normal chat and appear in its history. If the host or connection changes, reopen the bar to confirm the target. Back or a tap outside closes the bar.

Approval bubbles show complete tool arguments when a request can be handled there. Missing or lengthy arguments and requests needing detailed interaction open the app instead. Simple single-choice questions can be answered in the bubble. Expired requests cannot be submitted.

The microphone uses the phone's installed offline speech model and does not fall back to a cloud provider. If the model is unavailable, follow the setup guidance. If Android blocks background recording or returns silence, a separate foreground recording dialog brings recognized text back to the input bar. Sending still requires your action, and an existing chat draft is preserved.

## Companion room

The companion room is a separate full page with an animated Live2D character. It isn't the status pet above: the pet watches the agent for you, and the room is a place to spend a little time.

Tap the **Switch mode** button at the top of the chat list, then **Companion room**; if you've set a startup mode, the app opens straight into it. When the app comes with her, she swims in by herself the first time; after you remove her from the menu at the top right of the room, you can bring her back or import another asset pack (zip). Her assets stay on this phone.

### Open the room with your phone's assistant (Android)

In the room, open the **Her** tab, or **More** in a standalone room window. Under **Conversation**, open **System digital assistant** and tap **Choose the default assistant**. Select “DSH Go Companion” in Android Settings. Your phone's default-assistant gesture or button now opens the room and starts listening. The gesture or button depends on the phone. On the lock screen, unlock when Android prompts you. You can type if the microphone is unavailable, and you can switch back to your previous assistant from the same settings.

With **Include page text on wake** enabled, any text Android makes available appears as an attachment above the composer. You can remove it or send it to the companion model with your next message. To ask the companion what is on your calendar today or tomorrow, choose **Allow calendar access** on the same settings page. Query results go to the active model. You can revoke access in Android app permissions.

What you can do:

- Touch her: stroke her head to pat it, and tap her face, body or tail for different reactions. Three quick pokes make her dizzy. None of this calls a model or spends tokens.
- Move the phone: tilt it to one side and she drifts that way with the water, tips over a little, then finds her balance. Shake it hard a few times and she gets dizzy and lets out a stream of bubbles. None of this happens when the phone has reduced motion turned on, and shaking does nothing on phones without a motion sensor.
- Talk to her: type or use voice in the bar at the bottom. Choose how in **How she talks** in the menu at the top right:
  - **Light**: chat only. The phone uses the DeepSeek API key you saved in Settings to talk to the model directly, with no engine and no host. The chat stays on this phone, and **Start over** deletes it. Not available when you signed in with a DeepSeek account and saved no key.
  - **Full**: uses DSH on the current host, in its own conversation that stays out of the chat list. **View chat history** in the menu opens it, and **Start over** begins a new conversation while the old record stays on the host. She can use the host's tools. On this phone's own engine she can also operate the phone for you: that is her own conversation at work, so phone control's main switch can stay off. Anything that acts asks you first, payments and sending included, and only a tap on the screen counts as yes.
  - Until you choose, she uses Full while a host is connected and Light otherwise.
- Chat history: tap the history key at the top right, or pull her speech bubble down, and the history rises to half the screen while she keeps moving and talking above it; drag its handle up for full screen, where she shrinks into a round window at the top left, and down to put it away. In Full mode her replies show lists, tables, images and interactive components as in chats, and files a turn left open right there. Filter to **Images & files** or **About your screen**, or search; in Full mode, **Open in chat** opens her conversation on the host.
- Zoom: pinch to zoom and move.
- Her corner: there's a snack in the shell at the bottom left, a bubble floating on the right, and a seaweed cushion behind her. Tap the shell to give her a snack, the bubble to play, and the cushion to let her rest for a while. What she's doing shows under her name.
- Feed her, hold her: drag a snack out of the shell dish and let go at her mouth, and she eats it. Rest a finger on her to give her a hug. Tilt the phone and the reef shifts a little.
- Her voice: turn it on under **Her voice** in the menu and she reads her words aloud; she stops as soon as you type or use the microphone. Use the phone's own voice; pick one of the **Popular services** (Xiaomi MiMo, OpenAI, SiliconFlow, Alibaba Model Studio), add its key and choose a voice (with Xiaomi MiMo you can also clone a voice from a recording); or connect your own speech service: an OpenAI-compatible API (OpenAI, SiliconFlow, or your own GPT-SoVITS or CosyVoice server) or a custom HTTP API you describe. Tap **Preview** to check it works. With an external service, what she says is sent to it.
- About her: under **About her** in the menu, change her name, what she calls you, and her persona: who she is, her personality, how she talks, all of it, with **Reset** to start over. The default persona includes a few boundaries you can delete; only the format of her expression marks is added by the app.
- Getting closer: visit and pat her often and she slowly gets more familiar with you; **You two** in the menu shows how far you've come. Once you're close she hums more and has fonder words for a pat.
- Your other chats: while the room is open, she tells you when another chat finishes, fails or waits for your approval; tap Take a look to go there.
- Home-screen widget: add the Companion room widget to see what she's doing and the last thing she said. Tap it to visit.
- Her invitations: when you sit quietly with her for a while, she may now and then ask, above the input bar, whether you'd like to rest on the cushion together. Tap **Sure** and she leans back on it; tap **Not now** or just leave it, and she waits a while before asking again. She asks silently. Choose how often in **How often she speaks up** in the menu at the top right: **Now and then** by default (at most twice a day, at least 6 hours apart), **Often** or **Chatty** for more, **Quiet** for none. Mentions of your other chats count toward the same allowance.

She notices that you visit and pat her, and slowly gets more familiar with you; staying away for a few days doesn't upset her. Write down things you want her to remember in **What she remembers** in the menu. You can edit or delete them anytime.

On Android builds with notification settings, you can let her watch individual apps. The feature starts off with an empty list. Apps appear as notifications are observed after you turn it on. Grant notification access in Android, then choose which apps she may mention and which may also contribute a recent memory. Excerpts from selected apps go to the DeepSeek model you configured for her and count toward usage. The original text stays briefly in memory. She pauses on the lock screen and, after reconnecting, can catch up only on notifications still in the shade. Reminders follow her usual hours and speaking frequency. In both Light and Full mode, a recent memory from a notification stays on this phone and shows its app and observation time. It drops out of chat seven days after observation and you can delete it on the memory page. Answers that draw on notifications and any reply drafts stay out of chat history. The phone keeps app counts, usage receipts and identifiers for avoiding repeats. To get help replying, read the whole draft and confirm it. Sending still goes through phone control’s confirmation.

If this host's engine is older, she runs on the default preset and may ask to use tools. When "Something needs your confirmation" appears, tap it and handle the request in the regular chat.

## Workshop

The Workshop holds community-made theme packs, pixel pets, and companions. Open “Theme Workshop” in theme settings, or **Workshop** in pet settings or the Companion room menu.

The page has three tabs:

- **Browse**: browse a two-column visual card grid; search by name, author, description, tags, or category; filter by **Themes**, **Pixel pets**, or **Companions**, then refine with **Sort** (**Default**, **Trending**, **Most installed**, **Most liked**, **Newest**), per-kind **Category** chips, and popular tag chips (tap **Reset filters** when nothing matches). Cards show install and like counts once available. Tap an item for its cover, description, author (authors who claimed a Whale Island show their island number badge), license, size, and clickable tags (tapping a tag filters the list by it). Without signing in, you can tap **Like** or pick up to 2 tags under **Community impressions** (**Great look**, **Polished**, **Fun**, **Well adapted**, **Reliable**, **Useful**). Theme packs offer **Preview theme**: try **Chat** and **New chat** previews in **Light** and **Dark**, or toggle **Try across the app** to preview across the app without saving settings or leaving temporary files behind; closing or tapping **Exit preview** restores your look automatically, or tap **Install now** to keep it. Tap **Get** to download and install: a theme is added to your theme list, a pet is added to the pets you can choose, and a companion becomes the character in the room; you're asked first when something already on this phone would be overwritten. Browsing, liking, previewing, and installing need no sign-in.
- **Installed**: what came from the Workshop onto this phone. A new version, or an item withdrawn by its author or a reviewer, is marked here; open an item to update or uninstall it. This tab works offline. Tap **Share my setup** to pack your installed Workshop creations (and optional installed plugins) into a link, QR code, or file; recipients can select and install the Workshop items even when no host is connected.
- **My uploads**: what you sent in and where each one stands in review. Sign in with your GitHub account first. **Creator stats** at the top summarizes your **Approved works**, **Total installs**, and **Total likes**; having an approved work unlocks the **Workshop Creator** keepsake badge, and crossing total like or install milestones brings a celebration greeting in the Companion room.

To submit: tap **Submit** under **Browse** or **My uploads**. Pick a theme pack you saved or imported, a pet you imported, or your current companion. You can also tap **Choose a file** to pick a ZIP directly, without importing it first. Only a name is needed: the English name, ID, author, license and source link are optional, and when left empty they become the other name, an ID made from the name, your GitHub username, Author permission and your GitHub page. You can also choose a **Category** and tap **Suggested tags** (picking a local theme pack pre-fills its description and tags automatically). Then check the packed result, tick **I confirm I have the right to share this** and send it. A pet uses its first idle frame by default; you can turn it off. The app tries to capture just the character for a companion and renders a sample conversation for a theme. Review, replace, or remove a companion or theme cover before submitting; you can still submit if generation fails. Once it passes the format checks it is listed right away under **Browse**; if someone reports it, a reviewer looks and takes it down with a reason if needed. To take one back, open it and tap **Withdraw**.

If the phone's record of an unfinished submission can't be read, or keeps failing to clear, that step offers **Let go of this record**. It only deletes the record on this phone (if the phone's submission records can't be read as a whole, it clears the unfinished records of every account on this phone, and the confirmation says so) and doesn't ask the Workshop to cancel anything: if the Workshop already received the submission, it stays under **My uploads**; if not, you'll need to submit again.

Submitting, viewing your uploads and reporting need a GitHub account. Tap **Sign in with GitHub** and the app shows a code: open GitHub's verification page, enter the code and authorize, then come back to the app. This sign-in can only read your public GitHub profile (username and account number), not your repositories. It is kept on this phone; you can sign out in **My uploads**, and to withdraw the authorization completely, revoke it under Applications in your GitHub settings.

The first time you submit, view your uploads or report something, the app also asks you to confirm one thing: the Workshop tells who you are by your GitHub account, by sending your GitHub sign-in credential to the Workshop service, which asks GitHub whose it is. The page shows both addresses, the Workshop's and GitHub's, and the credential isn't sent to the Workshop until you tap **Agree and continue**. You can browse and install without agreeing.

If something is wrong with an item (infringement, unsuitable content), tap **Report** in its details and say why. A reviewer handles the report; an item isn't taken down automatically because it was reported.
