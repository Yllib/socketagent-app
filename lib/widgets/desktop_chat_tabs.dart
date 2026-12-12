import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/desktop_popouts.dart';
import '../services/desktop_workspace_controller.dart';
import 'session_window.dart';

/// The desktop chat pane: the open chat, plus any sessions open in tabs
/// beside it. The tab strip appears once a second session is open, and each
/// tab is a full chat that keeps running while another tab is shown.
///
/// When the open chat moves to another session (a new chat, a notification)
/// the session it showed stays open in a tab.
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

class _DesktopChatTabsState extends State<DesktopChatTabs> {
  late final ChatProvider _provider;
  DesktopTab? _main;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    _main = _openChat();
    _provider.addListener(_onProviderChanged);
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    super.dispose();
  }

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
    // The open chat shows it now, so it needs no tab of its own.
    if (next != null) tabs.close(next);
    if (previous != null &&
        !widget.popouts.contains(previous) &&
        _provider.sessionWindowsSupported(previous.serverId)) {
      tabs.keep(previous);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    return ListenableBuilder(
      listenable: tabs,
      builder: (context, _) {
        final selected = tabs.selectedTab;
        return Column(
          children: [
            // Always in the tree, so the chats below keep their state when
            // the strip appears or goes away.
            if (tabs.isEmpty)
              const SizedBox.shrink()
            else
              _TabStrip(tabs: tabs, popouts: widget.popouts),
            Expanded(
              child: IndexedStack(
                index: tabs.selected,
                children: [
                  HomeScreen(
                    key: const ValueKey('open-chat'),
                    embedded: true,
                    visible: widget.visible && selected == null,
                    sidebarVisible: widget.sidebarVisible,
                    onToggleSidebar: widget.onToggleSidebar,
                  ),
                  for (final tab in tabs.tabs)
                    SessionWindow(
                      key: ValueKey(tab),
                      serverId: tab.serverId,
                      sessionId: tab.sessionId,
                      embedded: true,
                      visible: widget.visible && selected == tab,
                      sidebarVisible: widget.sidebarVisible,
                      onToggleSidebar: widget.onToggleSidebar,
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({required this.tabs, required this.popouts});

  final DesktopTabs tabs;
  final DesktopPopouts popouts;

  /// Moves [tab] into a window of its own. It stays a tab when Windows
  /// refuses the window.
  Future<void> _popOut(
    BuildContext context,
    DesktopTab tab,
    String title,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    tabs.close(tab);
    if (await popouts.open(tab, title: title)) return;
    tabs.open(tab);
    messenger?.showSnackBar(
      const SnackBar(content: Text("Couldn't open a new window for this chat")),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    Session? find(String serverId, String id) => provider.sessions
        .where((s) => s.id == id && s.serverId == serverId)
        .firstOrNull;
    final openId = provider.activeSessionId;
    final openSession = openId == null || openId.isEmpty
        ? null
        : find(provider.activeSessionServerId ?? '', openId);
    return Container(
      height: 34,
      decoration: const BoxDecoration(
        color: Colors.black,
        border: Border(bottom: BorderSide(color: Colors.white12)),
      ),
      child: Row(
        children: [
          _Tab(
            title: _title(openSession, fallback: 'New chat'),
            running: openSession?.running ?? false,
            selected: tabs.selected == 0,
            onSelect: tabs.selectMain,
          ),
          Expanded(
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: false,
              itemCount: tabs.tabs.length,
              onReorderItem: tabs.reorder,
              itemBuilder: (context, i) {
                final tab = tabs.tabs[i];
                final session = find(tab.serverId, tab.sessionId);
                final title = _title(session, fallback: 'Chat');
                return ReorderableDragStartListener(
                  key: ValueKey(tab),
                  index: i,
                  child: _Tab(
                    title: title,
                    onPopOut: () => _popOut(context, tab, title),
                    running: session?.running ?? false,
                    selected: tabs.selected == i + 1,
                    onSelect: () => tabs.select(i + 1),
                    onClose: () => tabs.close(tab),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static String _title(Session? session, {required String fallback}) {
    final title = session?.title.trim() ?? '';
    return title.isEmpty ? fallback : title;
  }
}

/// One tab: a dot while the session works, its title, and a close button.
/// The open chat's tab has no close button. Middle-click closes too.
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
