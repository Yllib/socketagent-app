import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/desktop_popouts.dart';
import '../services/desktop_workspace_controller.dart';
import 'session_window.dart';

/// The desktop chat pane: every open chat in a tab of its own, each a full
/// chat that keeps running while another tab is shown.
///
/// One tab is the open chat, the session ChatProvider has active (see
/// [DesktopTabs.openChat]); the rest are [SessionWindow]s. They look and act
/// the same. When the open chat moves to another session (a new chat, a
/// notification) the session it showed stays open in a tab. Closing the open
/// chat's tab hides it, and closing the last tab leaves a new chat.
class DesktopChatTabs extends StatefulWidget {
  const DesktopChatTabs({
    super.key,
    required this.tabs,
    required this.popouts,
    required this.visible,
    required this.sidebarVisible,
    required this.onToggleSidebar,
  });

  final DesktopTabs tabs;
  final DesktopPopouts popouts;
  final bool visible;
  final bool sidebarVisible;
  final VoidCallback onToggleSidebar;

  @override
  State<DesktopChatTabs> createState() => _DesktopChatTabsState();
}

class _DesktopChatTabsState extends State<DesktopChatTabs>
    implements DesktopDockTarget {
  /// How far down from the pane's top a window dropped docks as a tab.
  static const _dockBand = 40.0;

  late final ChatProvider _provider;
  final _stripKey = GlobalKey<_TabStripState>();
  DesktopTab? _main;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    _main = _openChat();
    widget.tabs.openChatSession = _main;
    _provider.addListener(_onProviderChanged);
    widget.popouts.dockTarget = this;
    // After the first frame, so the tab strip's listeners aren't told about
    // a change while they build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_main != null) widget.tabs.openOpenChat();
      widget.tabs.addListener(_onTabsChanged);
      _listening = true;
    });
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    if (_listening) widget.tabs.removeListener(_onTabsChanged);
    if (identical(widget.popouts.dockTarget, this)) {
      widget.popouts.dockTarget = null;
    }
    super.dispose();
  }

  @override
  int? indexAt(Offset point) {
    final box = context.findRenderObject();
    if (!mounted || !widget.visible || box is! RenderBox || !box.attached) {
      return null;
    }
    final band =
        box.localToGlobal(Offset.zero) & Size(box.size.width, _dockBand);
    if (!band.contains(point)) return null;
    return _stripKey.currentState?.insertIndexAt(point.dx) ??
        widget.tabs.tabs.length;
  }

  @override
  void dock(DesktopTab tab, int index) => widget.tabs.insert(tab, index);

  DesktopTab? _openChat() {
    final id = _provider.activeSessionId;
    final serverId = _provider.activeSessionServerId;
    if (id == null || id.isEmpty || serverId == null) return null;
    return DesktopTab(serverId, id);
  }

  void _onProviderChanged() {
    final next = _openChat();
    if (next == _main) return;
    final previous = _main;
    _main = next;
    final tabs = widget.tabs;
    tabs.openChatSession = next;
    // The open chat shows it now, so it needs no tab of its own.
    if (next != null) tabs.close(next);
    // A closed open chat stays closed until a session opens in it.
    if (!tabs.hasOpenChat) {
      if (next != null) tabs.openOpenChat();
      return;
    }
    if (previous != null &&
        !widget.popouts.contains(previous) &&
        _provider.sessionWindowsSupported(previous.serverId)) {
      tabs.keep(previous);
    }
  }

  /// With every tab closed, the open chat, hidden since its tab closed,
  /// lets go of its session and becomes a new chat.
  void _onTabsChanged() {
    final main = _main;
    if (!widget.tabs.isEmpty || main == null) return;
    _provider.createNewSession(serverId: main.serverId);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    return ListenableBuilder(
      listenable: Listenable.merge([tabs, widget.popouts.dockHover]),
      builder: (context, _) {
        final entries = tabs.tabs;
        // The strip also shows while a window hovers to dock, so the spot
        // it will take is visible.
        final showStrip =
            !tabs.isEmpty || widget.popouts.dockHover.value != null;
        // IndexedStack keeps hidden children animating, so each chat is
        // under a TickerMode that stops its spinners and cursor while
        // another tab shows.
        Widget openChat() => TickerMode(
          key: const ValueKey('open-chat'),
          enabled: tabs.showsOpenChat,
          child: HomeScreen(
            embedded: true,
            visible: widget.visible && tabs.showsOpenChat,
            sidebarVisible: widget.sidebarVisible,
            onToggleSidebar: widget.onToggleSidebar,
          ),
        );
        return Column(
          children: [
            // Always in the tree, so the chats below keep their state when
            // the strip appears or goes away.
            if (showStrip)
              _TabStrip(key: _stripKey, tabs: tabs, popouts: widget.popouts)
            else
              const SizedBox.shrink(),
            Expanded(
              child: IndexedStack(
                // With no tab selected, the open chat after the tabs shows.
                index: tabs.selected < 0 ? entries.length : tabs.selected,
                children: [
                  for (final tab in entries)
                    if (tab == DesktopTabs.openChat)
                      openChat()
                    else
                      TickerMode(
                        key: ValueKey(tab),
                        enabled: tabs.selectedTab == tab,
                        child: SessionWindow(
                          serverId: tab.serverId,
                          sessionId: tab.sessionId,
                          embedded: true,
                          visible: widget.visible && tabs.selectedTab == tab,
                          sidebarVisible: widget.sidebarVisible,
                          onToggleSidebar: widget.onToggleSidebar,
                        ),
                      ),
                  // Kept in the tree while its tab is closed.
                  if (!tabs.hasOpenChat) openChat(),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The tab strip. A tab dragged sideways moves along the strip, and one
/// pulled up or down out of it moves into a window of its own that follows
/// the cursor. A window dragged back over the strip marks where it will
/// dock.
class _TabStrip extends StatefulWidget {
  const _TabStrip({super.key, required this.tabs, required this.popouts});

  final DesktopTabs tabs;
  final DesktopPopouts popouts;

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
  /// How far past the strip's top or bottom edge a dragged tab tears out.
  static const _tearDistance = 30.0;

  final Map<DesktopTab, GlobalKey> _keys = {};
  final Map<DesktopTab, String> _titles = {};
  DesktopTab? _dragging;
  Offset _dragStart = Offset.zero;
  bool _moved = false;

  DesktopTabs get _tabs => widget.tabs;

  GlobalKey _keyFor(DesktopTab tab) => _keys.putIfAbsent(tab, GlobalKey.new);

  Rect? _rectOf(DesktopTab tab) {
    final box = _keys[tab]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The index in [DesktopTabs.tabs] a tab dropped at [x] takes.
  int insertIndexAt(double x) {
    final tabs = _tabs.tabs;
    for (var i = 0; i < tabs.length; i++) {
      final rect = _rectOf(tabs[i]);
      if (rect != null && x < rect.center.dx) return i;
    }
    return tabs.length;
  }

  void _onDown(DesktopTab tab, PointerDownEvent event) {
    if (event.buttons != kPrimaryMouseButton) return;
    _dragging = tab;
    _dragStart = event.position;
    _moved = false;
  }

  void _onMove(PointerMoveEvent event) {
    final tab = _dragging;
    final strip = context.findRenderObject();
    if (tab == null || strip is! RenderBox) return;
    final local = strip.globalToLocal(event.position);
    if (local.dy < -_tearDistance ||
        local.dy > strip.size.height + _tearDistance) {
      _dragging = null;
      _popOut(tab, _titles[tab] ?? 'Chat', drag: true);
      return;
    }
    if (!_moved && (event.position - _dragStart).distance < 6) return;
    _moved = true;
    final from = _tabs.tabs.indexOf(tab);
    final rect = _rectOf(tab);
    if (from < 0 || rect == null || rect.contains(event.position)) return;
    final to = insertIndexAt(event.position.dx);
    _tabs.reorder(from, to > from ? to - 1 : to);
  }

  void _onUp(PointerEvent _) => _dragging = null;

  /// Moves [tab] into a window of its own. It stays a tab when Windows
  /// refuses the window.
  Future<void> _popOut(
    DesktopTab tab,
    String title, {
    bool drag = false,
  }) async {
    final target = _sessionOf(context.read<ChatProvider>(), tab);
    if (target == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    _tabs.close(tab);
    if (await widget.popouts.open(target, title: title, drag: drag)) return;
    _tabs.open(tab);
    messenger?.showSnackBar(
      const SnackBar(content: Text("Couldn't open a new window for this chat")),
    );
  }

  /// What the strip shows for [tab]: whether it has a session yet, its
  /// title, and whether that session is working.
  static _TabLabel _labelOf(ChatProvider provider, DesktopTab tab) {
    final target = _sessionOf(provider, tab);
    final session = target == null
        ? null
        : provider.sessions
              .where(
                (s) =>
                    s.id == target.sessionId && s.serverId == target.serverId,
              )
              .firstOrNull;
    final title = session?.title.trim() ?? '';
    return (
      hasSession: target != null,
      title: title.isNotEmpty
          ? title
          : target == null
          ? 'New chat'
          : 'Chat',
      running: session?.running ?? false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs.tabs;
    _keys.removeWhere((tab, _) => !tabs.contains(tab));
    final accent = Theme.of(context).colorScheme.primary;
    return Listener(
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: Container(
        height: 34,
        decoration: const BoxDecoration(
          color: Colors.black,
          border: Border(bottom: BorderSide(color: Colors.white12)),
        ),
        // The strip reads only these labels from the provider, so a
        // streaming reply does not rebuild it.
        child: Selector<ChatProvider, List<_TabLabel>>(
          selector: (_, provider) => [
            for (final tab in tabs) _labelOf(provider, tab),
          ],
          builder: (context, labels, _) => ValueListenableBuilder<int?>(
            valueListenable: widget.popouts.dockHover,
            builder: (context, hover, _) {
              Widget marker(int index) => SizedBox(
                width: 2,
                child: ColoredBox(
                  color: hover == index ? accent : Colors.transparent,
                ),
              );
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (i, tab) in tabs.indexed) ...[
                      marker(i),
                      _tabFor(tab, i, labels[i]),
                    ],
                    marker(tabs.length),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// The session [tab] shows: its own, or the open chat's for
  /// [DesktopTabs.openChat]. Null for a new chat that has none yet.
  static DesktopTab? _sessionOf(ChatProvider provider, DesktopTab tab) {
    if (tab != DesktopTabs.openChat) return tab;
    final id = provider.activeSessionId;
    final serverId = provider.activeSessionServerId;
    if (id == null || id.isEmpty || serverId == null) return null;
    return DesktopTab(serverId, id);
  }

  Widget _tabFor(DesktopTab tab, int index, _TabLabel label) {
    final title = label.title;
    _titles[tab] = title;
    return Listener(
      key: _keyFor(tab),
      onPointerDown: (event) => _onDown(tab, event),
      child: _Tab(
        title: title,
        onPopOut: label.hasSession ? () => _popOut(tab, title) : null,
        running: label.running,
        selected: _tabs.selected == index,
        onSelect: () => _tabs.select(index),
        onClose: () => _tabs.close(tab),
      ),
    );
  }
}

typedef _TabLabel = ({bool hasSession, String title, bool running});

/// One tab: a dot while the session works, its title, and a close button.
/// Middle-click closes too.
class _Tab extends StatelessWidget {
  const _Tab({
    required this.title,
    required this.running,
    required this.selected,
    required this.onSelect,
    this.onClose,
    this.onPopOut,
  });

  final String title;
  final bool running;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback? onClose;
  final VoidCallback? onPopOut;

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final close = onClose;
    final popOut = onPopOut;
    final choice = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: [
        if (popOut != null)
          PopupMenuItem(value: popOut, child: const Text('Move to new window')),
        if (close != null)
          PopupMenuItem(value: close, child: const Text('Close tab')),
      ],
    );
    choice?.call();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final close = onClose;
    return Listener(
      onPointerDown: (event) {
        if (close != null && event.buttons == kMiddleMouseButton) close();
      },
      child: InkWell(
        onTap: onSelect,
        onSecondaryTapUp: onPopOut == null && onClose == null
            ? null
            : (details) => _showMenu(context, details.globalPosition),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 220),
          padding: EdgeInsets.only(left: 12, right: close == null ? 12 : 2),
          decoration: BoxDecoration(
            border: Border(
              right: const BorderSide(color: Colors.white12),
              bottom: BorderSide(
                color: selected ? accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (running) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? Colors.white : Colors.white60,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (close != null)
                IconButton(
                  tooltip: 'Close tab',
                  onPressed: close,
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  icon: const Icon(Icons.close, color: Colors.white54),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
