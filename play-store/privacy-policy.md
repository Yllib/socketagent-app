# SocketAgent privacy policy

Effective December 30, 2026

SocketAgent is published by Rubano Enterprises, LLC. This policy covers the SocketAgent app for Android, Windows and the web, the companion server you install on your own computers, and the relay service Rubano Enterprises runs at relay.jarofdirt.info.

## The short version

- Your chats, files and tool output travel end-to-end encrypted between your devices and your computers. Rubano Enterprises cannot read them.
- Your account vault and project boards are encrypted on your devices before they reach the relay. Rubano Enterprises cannot read them either.
- SocketAgent has no analytics, advertising or crash-reporting SDKs. It does not sell personal data or build marketing profiles.
- The AI work itself happens through the AI provider account you sign in with on your computer: Anthropic for Claude, OpenAI for Codex, or Google for Gemini. Those providers receive your prompts and whatever their agents read on your computer, under their own terms.

## What the relay receives and stores

The relay connects your devices to your computers when they are not on the same network. It handles the following.

**Connection data.** To route traffic, the relay sees random pairing and room identifiers, your computer's public key, the IP addresses of connecting devices and computers, and the size and timing of encrypted messages. It uses IP addresses to limit abuse and does not log them. A computer's room record is deleted after 400 days without a connection.

**Notifications.** Your device gives the relay a Firebase Cloud Messaging token, its platform, the computer it is paired with and your subscription token, and your computer sends the relay the tokens of the devices paired with it. The relay passes notifications to Firebase, which delivers them. A notification carries a title (the session title, folder name or task name) and a short body, such as the start of the agent's reply, a question the agent is asking, or a task result. Your computer seals that text so only your device can open it. The relay and Firebase see only an encrypted blob.

**Purchases and subscriptions.**

- Google Play: the product ID, purchase token, subscription status and expiration or cancellation state, used to check access and prevent purchase fraud.
- Stripe (Windows, web and direct-download builds): you enter your email, which goes through the relay to Stripe to start checkout. Stripe stores your email and payment details. The relay does not store your email. It issues a signed subscription token that names your Stripe customer ID.
- Subscribers from before Google Play billing have a signed subscription token that contains their email. The relay reads the email from the token when it checks access and does not store it.
- Complimentary access codes: the relay stores the email the code was issued to.

**Account vault and PIN.** If you sign in with Google, the relay stores your encrypted account vault, a random account ID, and when the vault was created and last updated. It also stores a PIN record that lets a new device unlock your account key: a PIN ID, values derived from your PIN that the relay checks without learning the PIN, and a count of failed tries so it can lock out guessing. See "Account, Google sign-in and Google Drive".

**Project boards.** Boards are encrypted on your devices and computers with a key the relay never receives. The relay stores the encrypted records together with the board ID, record IDs, version numbers, sizes and times written. Outside services you connect to a board, such as a ticket system, can add items to it with an intake key that only allows adding, not reading.

**Setup handoffs.** When you move SocketAgent's setup to another device with a QR code, the relay holds an encrypted copy for a few minutes until the other device collects it.

**Usage counts.** So Rubano Enterprises can count how many people use SocketAgent and how often, the relay records which subscriptions connected on each day and which computers they connected to. It records them under anonymous names: keyed hashes of the subscription and the computer's room that hold no email, purchase token, IP address, device detail or content. Each day has one record per subscription and computer pair, whatever was done.

**Reports you send.** The relay stores a report only when you tap a report button.

- **Report response** sends the reported AI response, your selected reason, the app version and distribution, the agent backend and a random report ID.
- **Report** on an error sends the error ID, type, message and time, the app version and distribution, your operating system and version, and the companion server's version and backend.

Both kinds of report include your subscription token so the relay can record whether the reporter has an active subscription. The relay stores that yes or no answer, not the token.

## Account, Google sign-in and Google Drive

Signing in with Google is optional. It lets your devices share saved computers, projects and boards without pairing each one by hand.

When you sign in, SocketAgent asks Google for:

- your email address and basic profile, to show which account is signed in;
- access to SocketAgent's own hidden app folder in your Google Drive. SocketAgent cannot see or change any other file in your Drive.

SocketAgent saves one file in that folder, `socketagent-account-key.json`. It holds your account ID, a PIN ID, and your account key sealed so that it opens only with your PIN together with a value the relay releases after checking your PIN. Neither Google nor the relay can open it alone. Your email address and Google sign-in tokens stay on your devices and with Google. SocketAgent does not send them to Rubano Enterprises or the relay.

Your devices encrypt the account vault with your account key before uploading it. The vault holds:

- your saved computers and their connection details;
- the devices on your account, with their names (for example your phone's model or your PC's name) and platforms, and the browsers signed in to the web app;
- your subscription token and the email it was bought with, if any;
- pinned sessions, your projects and which sessions belong to them;
- the keys to your project boards;
- the web app's device key.

SocketAgent can also show your account key as a recovery key. Anyone with the recovery key can open your account without Google, so keep it private.

SocketAgent's use and transfer of information received from Google APIs will adhere to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

## On your devices and computers

**The app** stores, on your device: your saved computers and their keys, session lists, cached transcripts, drafts, messages and attachments waiting to send, settings, your account key and a copy of your vault, board caches, your ElevenLabs API key if you set one, and a local log of errors. Keys and secrets go in the platform's secure storage. Files you download go to your device's Downloads folder. The web app keeps its data in your browser and forgets it after 30 days unused, or when you close the browser if you choose not to be remembered.

**The companion server** stores, on your computer: chat history and session details, scheduled tasks and their results, files sent to your device (30 days by default), full command output (trimmed to 10 KB after a day), paired devices and their notification tokens, computer links, board keys and caches, browser profiles used by agents, and secrets you enter through secure input. Secrets are stored as files readable only by your user account. Agents on that computer can use them and see their names, but the server removes their values from what it shows you. The server's log records session titles and working directories.

You control this data. Deleting a session in the app deletes its history on the computer, including saved copies and images. Uninstalling the companion server or deleting its data folder removes the rest.

## Third parties

**AI providers.** Your computer runs Claude Code, OpenAI Codex or Google's Antigravity CLI under your own account. They receive your prompts, the names of secrets available to the agent (not their values), and whatever the agent reads or runs on your computer. Those tools may send their own usage data to their providers. SocketAgent turns this off for Gemini.

If you switch a chat to another provider, your computer sends the new provider the recent part of that chat's transcript, up to about 120 KB, along with the chat's saved memory and open tasks. The new agent can search the rest of the transcript.

**OpenAI voice calls.** If you start a Codex voice call or answer a call from an agent, your device streams microphone audio directly to OpenAI's realtime service, and the transcript is saved to the session on your computer. For a call from an agent, your computer also sends OpenAI the agent's reason for calling, its notes for the call and its answers to your questions, even when the agent runs on Claude or Gemini.

**Voice input.** Dictation runs on your device. Microphone audio goes nowhere else.

**ElevenLabs.** If you choose ElevenLabs for text-to-speech with your own API key, the app sends ElevenLabs the text to be spoken.

**Google.** Firebase Cloud Messaging delivers notifications. Google Play Billing handles Play purchases. Google Sign-In and Google Drive are used when you sign in with Google. You can point notifications at your own Firebase project instead.

**Stripe** handles purchases in builds outside Google Play.

**Downloads and updates.** The app downloads speech and voice models from GitHub and Moonshine AI, and fonts from Google Fonts. The Windows app and direct-download Android app check GitHub for updates. The companion server checks GitHub for updates every minute and installs packages from npm, Node.js from nodejs.org, and the AI tools from their publishers. These requests reveal your IP address to those services.

**Sign-ins you complete in the app.** When you sign your computer in to a service through the app, such as Claude, the app passes the resulting sign-in code or session to your computer. It does not send it to Rubano Enterprises.

**Websites agents visit.** When an agent uses a browser or shows an image from the web, your computer contacts that site the way a browser does.

**AI connector.** If you expose your computer's AI connector through your own tunnel and approve a client such as Claude or ChatGPT, that client can run commands, read transcripts and start agents on your computer. What it reads goes to that client's provider.

## Device permissions

- Camera: scanning pairing QR codes.
- Microphone: dictation, Codex voice calls and calls from agents. A call from an agent can keep the microphone on while the screen is off, until the call ends.
- Notifications and exact alarms: notifications and reminders.
- Display over other apps: showing a sign-in code while you complete a sign-in.
- Bluetooth: routing audio to a headset.
- Full-screen notifications: showing an incoming call from an agent.
- Digital assistant: opening SocketAgent from the side key. It does not read your screen.

SocketAgent does not request your location, contacts or photos. It reads the clipboard only when you paste.

## How data is used

SocketAgent uses the data described above only to run connections, deliver notifications, verify purchases, sync your account and boards across your devices, provide features you turn on, review reports, prevent abuse, and count how many people use SocketAgent and how often. It does not sell personal data or use it for advertising or marketing profiles.

## Retention and deletion

- **Notification registrations** stay on the relay until the device is removed or its registration is replaced.
- **Purchase records** stay while needed to provide access, reconcile purchases, prevent fraud and meet legal obligations.
- **Reports** stay as long as needed to review them, address abuse and document the action taken.
- **Board records** stay until the board is deleted. The relay keeps a marker that the board ID was deleted, so it cannot be reused.
- **Delete account** in Settings > Account deletes your vault, PIN record and boards from the relay and the key file from your Google Drive, and signs every device out. The relay keeps a marker that the account ID was deleted, with no other content. Saved computers stay on each device.
- **Usage counts** keep daily records for 90 days. After that, only monthly totals remain, along with the first day each anonymous name was seen.
- **Removing a device** creates a new account key. The relay keeps the old encrypted vault, frozen, so your other devices can move to the new key. Delete account removes it too.

You can delete the key file yourself in Google Drive under Settings > Manage apps > SocketAgent > Delete hidden app data. To request removal of anything else the relay holds, such as notification registrations, purchase records or a report, contact us at the address below. We may need purchase, pairing or report details to find the record.

## Security

SocketAgent encrypts all traffic in transit, and chat, file, account and board content end to end. No system is perfectly secure, and SocketAgent keeps what it collects to what its features need.

## Age restriction

SocketAgent is intended for adults age 18 and older. It is not directed to children.

## Changes

We update this policy when SocketAgent's features or data practices change. The date at the top identifies the current version.

## Contact

Rubano Enterprises, LLC  
[google@rubanoenterprises.com](mailto:google@rubanoenterprises.com)
