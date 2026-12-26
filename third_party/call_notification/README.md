# call_notification

Ours, not third party code. Shows an agent's call with Android's
`CallStyle`, the pop-up a regular phone call uses. `flutter_local_notifications`
has no support for it.

It is a plugin and not a channel in `MainActivity` because a push rings the
phone from a background isolate, where no activity runs. Taps use the intents of
`flutter_local_notifications`, so that package reports them to Dart.
