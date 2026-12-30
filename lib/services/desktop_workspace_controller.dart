import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'desktop_popouts.dart';
import 'desktop_shortcuts.dart';

/// Selects the desktop conversation pane without adding a full-screen route,
/// and passes keyboard shortcuts to the pane that handles them.
class DesktopWorkspaceController extends ChangeNotifier {
  int _revision = 0;
  int get revision => _revision;
  bool get hasConversation => _revision > 0;

  final _shortcuts = StreamController<DesktopShortcut>.broadcast();

  /// The chats open in tabs.
  final tabs = DesktopTabs();
  final popouts = DesktopPopouts();

  /// Session shortcuts go to the sidebar, find to the open chat.
  Stream<DesktopShortcut> get shortcuts => _shortcuts.stream;

  /// Shows the open chat in its tab.
  void openConversation() {
    _revision++;
    tabs.openOpenChat();
    notifyListeners();
  }

  void sendShortcut(DesktopShortcut shortcut) => _shortcuts.add(shortcut);

  @override
  void dispose() {
    _shortcuts.close();
    tabs.dispose();
    popouts.dispose();
    super.dispose();
  }
}

/// A session open in a desktop tab of its own.
@immutable
class DesktopTab {
  const DesktopTab(this.serverId, this.sessionId);

  final String serverId;
  final String sessionId;

  @override
  bool operator ==(Object other) =>
      other is DesktopTab &&
      other.serverId == serverId &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(serverId, sessionId);
}

/// The desktop chat's tabs, in strip order. Every open chat is a tab, the
/// open chat included: [open] stands for it, wherever it sits. With no tabs
/// there is no strip, and the open chat shows alone.
class DesktopTabs extends ChangeNotifier {
  /// The tab of the open chat, the session ChatProvider has active.
  static const openChat = DesktopTab('', '');

  final List<DesktopTab> _tabs = [];

  /// Index into [tabs], or -1 when there are none.
  int _selected = -1;

  List<DesktopTab> get tabs => List.unmodifiable(_tabs);
  int get selected => _selected;
  bool get isEmpty => _tabs.isEmpty;

  /// Whether the open chat has a tab. Once it is closed it stays hidden
  /// until it is opened again.
  bool get hasOpenChat => _tabs.contains(openChat);

  /// The session the open chat shows, kept current by the tab pane. A chat
  /// in a tab of its own cannot see it otherwise.
  DesktopTab? openChatSession;

  /// Whether a session opened from the list gets a tab of its own instead
  /// of taking the open chat's. A new chat in a tab counts as open before it
  /// has a session, since a message may be half written in it.
  bool keepsOpenChat({required bool hasSession, required bool isNewChat}) =>
      hasSession || (isNewChat && hasOpenChat);

  /// Shows [session] where it already lives: the open chat's tab when the
  /// open chat has it, otherwise a tab of its own.
  void show(DesktopTab session) =>
      open(session == openChatSession ? openChat : session);

  /// The selected tab, or null when there are none.
  DesktopTab? get selectedTab => _selected < 0 ? null : _tabs[_selected];

  /// Whether the open chat is the one showing.
  bool get showsOpenChat => _selected < 0 || _tabs[_selected] == openChat;

  bool contains(DesktopTab tab) => _tabs.contains(tab);

  /// Opens [tab] after the selected one, or selects it if already open.
  void open(DesktopTab tab) {
    var index = _tabs.indexOf(tab);
    if (index < 0) {
      index = _selected + 1;
      _tabs.insert(index, tab);
    }
    _selected = index;
    notifyListeners();
  }

  /// Shows the open chat, giving it a tab after the selected one if it has
  /// none.
  void openOpenChat() => open(openChat);

  /// Keeps [tab] in a tab just before the open chat's, without selecting
  /// it: the open chat moved on to another session, and this one should
  /// stay a tab away.
  void keep(DesktopTab tab) {
    if (_tabs.contains(tab)) return;
    final at = math.max(0, _tabs.indexOf(openChat));
    _tabs.insert(at, tab);
    if (_selected >= at) _selected++;
    notifyListeners();
  }

  void select(int index) {
    if (_tabs.isEmpty) return;
    final next = index.clamp(0, _tabs.length - 1);
    if (next == _selected) return;
    _selected = next;
    notifyListeners();
  }

  /// Selects the next tab (1) or the previous one (-1), wrapping around.
  void cycle(int direction) {
    if (_tabs.length < 2) return;
    select((_selected + direction) % _tabs.length);
  }

  /// Closes [tab]. Closing the selected tab selects the one after it, or
  /// the one before when it was last.
  void close(DesktopTab tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    _tabs.removeAt(index);
    if (_selected > index || _selected >= _tabs.length) _selected--;
    notifyListeners();
  }

  /// Opens [tab] at [index] in [tabs] and selects it, or moves it there
  /// when it is already open.
  void insert(DesktopTab tab, int index) {
    final at = index.clamp(0, _tabs.length);
    final from = _tabs.indexOf(tab);
    if (from >= 0) {
      reorder(from, from < at ? at - 1 : at);
    } else {
      _tabs.insert(at, tab);
    }
    _selected = _tabs.indexOf(tab);
    notifyListeners();
  }

  /// Moves the tab at [from] to [to], both indexes into [tabs].
  void reorder(int from, int to) {
    if (from == to) return;
    final selected = selectedTab;
    final tab = _tabs.removeAt(from);
    _tabs.insert(to.clamp(0, _tabs.length), tab);
    if (selected != null) _selected = _tabs.indexOf(selected);
    notifyListeners();
  }
}
