import 'dart:async';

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

  /// Chats open in tabs beside the open chat.
  final tabs = DesktopTabs();
  final popouts = DesktopPopouts();

  /// Session shortcuts go to the sidebar, find to the open chat.
  Stream<DesktopShortcut> get shortcuts => _shortcuts.stream;

  /// Shows the open chat, in its tab when tabs are open.
  void openConversation() {
    _revision++;
    tabs.selectMain();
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

/// The desktop chat's tabs. The first tab is always the open chat, the
/// session ChatProvider has active; [tabs] are the others, each a full chat
/// bound to its own session. With no other tabs there is no tab strip.
class DesktopTabs extends ChangeNotifier {
  final List<DesktopTab> _tabs = [];

  /// 0 is the open chat, i + 1 is [tabs][i].
  int _selected = 0;

  List<DesktopTab> get tabs => List.unmodifiable(_tabs);
  int get selected => _selected;
  bool get isEmpty => _tabs.isEmpty;

  /// The selected tab, or null when the open chat is selected.
  DesktopTab? get selectedTab => _selected == 0 ? null : _tabs[_selected - 1];

  bool contains(DesktopTab tab) => _tabs.contains(tab);

  /// Opens [tab] after the selected one, or selects it if already open.
  void open(DesktopTab tab) {
    var index = _tabs.indexOf(tab);
    if (index < 0) {
      index = _selected;
      _tabs.insert(index, tab);
    }
    _selected = index + 1;
    notifyListeners();
  }

  /// Keeps [tab] in a tab without selecting it: the open chat moved on to
  /// another session, and this one should stay a tab away.
  void keep(DesktopTab tab) {
    if (_tabs.contains(tab)) return;
    _tabs.insert(0, tab);
    if (_selected > 0) _selected++;
    notifyListeners();
  }

  void selectMain() => select(0);

  void select(int index) {
    final next = index.clamp(0, _tabs.length);
    if (next == _selected) return;
    _selected = next;
    notifyListeners();
  }

  /// Selects the next tab (1) or the previous one (-1), wrapping around.
  void cycle(int direction) {
    if (_tabs.isEmpty) return;
    final count = _tabs.length + 1;
    select((_selected + direction) % count);
  }

  void close(DesktopTab tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    _tabs.removeAt(index);
    if (_selected > index + 1 || _selected > _tabs.length) _selected--;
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
    _selected = _tabs.indexOf(tab) + 1;
    notifyListeners();
  }

  /// Moves the tab at [from] to [to], both indexes into [tabs].
  void reorder(int from, int to) {
    if (from == to) return;
    final selected = selectedTab;
    final tab = _tabs.removeAt(from);
    _tabs.insert(to.clamp(0, _tabs.length), tab);
    if (selected != null) _selected = _tabs.indexOf(selected) + 1;
    notifyListeners();
  }
}
