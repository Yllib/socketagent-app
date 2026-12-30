# Call permission declarations

Sent to Google with v1.1.19 (code 320) on December 30, 2026. Play Console offers
both forms only once a draft release holds a bundle with these permissions. The
release page's errors link to them. Until both are saved, the publishing API
refuses to commit the release with a 403.

What the Console asked for:

- Foreground service: a use case, answered "Background audio input", and the
  video link. It had no fields for the texts below.
- Full-screen intent: the app's core functionality, answered "Other". It had no
  description field either.

The texts below stay as the answer if a reviewer asks for more.

## What the permissions are for

An agent running on the user's own computer can call the user when it needs a
spoken answer. The phone rings, the user answers or declines, and they talk to a
voice assistant that passes the answer back to the agent.

- `FOREGROUND_SERVICE_MICROPHONE` with `CallService` keeps the microphone during
  a call the user answered, while the screen is off or another app is open.
- `USE_FULL_SCREEN_INTENT` shows the incoming call over a locked screen.

## Foreground service: microphone

**Use case:** background audio input.

**Description:** SocketAgent rings the user when an agent on their own computer
needs a spoken answer. The microphone starts only after the user taps Answer and
grants the microphone permission. The foreground service starts with the
microphone and stops when the call ends. While it runs, a notification says
"On a call with" and the agent's name, and tapping it returns to the call.

**If the task is deferred:** the call has no sound from the user. A live
conversation cannot start later.

**If the task is interrupted:** Android silences the microphone when the user
leaves the app or the screen turns off. The assistant stops hearing them in the
middle of the call.

## Full-screen intent

**Is the app's core function an alarm clock or receiving calls?** No. Agent calls
are one feature of a remote control app for coding agents.

**Description:** The permission is used only for an incoming agent call, which
rings for up to one minute and needs an answer right away. SocketAgent never uses
it for messages, finished work, reminders or advertising. Google does not grant
it on install. The app offers "Allow full-screen calls" after a call and in
Settings, and that button opens Android's own setting. Without it, calls arrive
as an ordinary call notification and work the same way.

## Video

`evidence/calls-demo-2026-12-30.mp4`, 71 seconds, 720 x 1600, no sound.
SHA-256: `79e2d8ac386a6ae8494212c8230113b425476b360fb5a23e5659d3b421722eb2`

Recorded on an Android 15 emulator with a locally built Play flavor of 1.1.18,
not a Play Store installation. It is one recording with idle time cut out. The
call and the voice are live.

1. A call arrives while the user is on the home screen. They tap Answer.
2. Android asks for the microphone and the user allows it.
3. The call is live and the assistant speaks.
4. The user goes to the home screen. The notification shade shows the call
   notification and Android's microphone indicator.
5. They tap the notification, return to the call and end it.
6. They tap "Allow full-screen calls" and turn on Android's setting.
7. The next call arrives with the screen off and fills the screen.

Public copy: https://rubanoenterprises.com/socketagent/review/calls-demo-2026-12-30.mp4

## Official requirements

- https://support.google.com/googleplay/android-developer/answer/13392821, which covers both
