# call_notification

Ours, not third party code. Shows an agent's call with Android's
`CallStyle`, the pop-up a regular phone call uses. `flutter_local_notifications`
has no support for it.

It is a plugin and not a channel in `MainActivity` because a push rings the
phone from a background isolate, where no activity runs. Taps use the intents of
`flutter_local_notifications`, so that package reports them to Dart.

Android drops a pop-up for good once the notification drawer opens. While the
call rings and the phone is in use, the plugin posts the notification again
every two seconds, which brings the pop-up back when the drawer closes.

From Android 14 the user decides whether an app may take over a locked screen,
and Google Play installs start with that off. `canFillScreen` reads the setting
and `openFillScreenSettings` opens it.
