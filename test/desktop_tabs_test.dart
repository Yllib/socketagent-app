import 'package:app/services/desktop_workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const open = DesktopTabs.openChat;
  const a = DesktopTab('s', 'a');
  const b = DesktopTab('s', 'b');
  const c = DesktopTab('s', 'c');

  test('a new tab opens after the selected one and is selected', () {
    final tabs = DesktopTabs()
      ..openOpenChat()
      ..open(a);
    expect(tabs.tabs, [open, a]);
    expect(tabs.selectedTab, a);
    tabs.select(0);
    tabs.open(b);
    expect(tabs.tabs, [open, b, a]);
    expect(tabs.selectedTab, b);
  });

  test('showing a session uses the open chat when it has that session', () {
    final tabs = DesktopTabs()
      ..openOpenChat()
      ..open(a)
      ..openChatSession = b;
    tabs.show(b);
    expect(tabs.tabs, [open, a]);
    expect(tabs.selectedTab, open);
    tabs.show(c);
    expect(tabs.tabs, [open, c, a]);
    expect(tabs.selectedTab, c);
  });

  test('another session leaves a new chat its tab', () {
    final tabs = DesktopTabs();
    bool keeps({bool hasSession = false, bool isNewChat = false}) =>
        tabs.keepsOpenChat(hasSession: hasSession, isNewChat: isNewChat);
    // The new chat left behind when the last tab closes has no tab.
    expect(keeps(isNewChat: true), isFalse);
    tabs.openOpenChat();
    expect(keeps(isNewChat: true), isTrue);
    expect(keeps(hasSession: true), isTrue);
    expect(keeps(), isFalse);
  });

  test('opening a tab that is already open selects it', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b)
      ..open(a);
    expect(tabs.tabs, [a, b]);
    expect(tabs.selectedTab, a);
  });

  test('closing the selected tab selects the one after it, else before', () {
    final tabs = DesktopTabs()
      ..openOpenChat()
      ..open(a)
      ..open(b)
      ..select(1);
    tabs.close(a);
    expect(tabs.selectedTab, b);
    tabs.close(b);
    expect(tabs.selectedTab, open);
    tabs.close(open);
    expect(tabs.selected, -1);
    expect(tabs.isEmpty, isTrue);
    expect(tabs.showsOpenChat, isTrue);
  });

  test('the open chat is a tab like any other', () {
    final tabs = DesktopTabs()
      ..openOpenChat()
      ..open(a)
      ..open(b);
    expect(tabs.tabs, [open, a, b]);
    // It moves, and keeps its selection when another tab moves past it.
    tabs.reorder(0, 2);
    expect(tabs.tabs, [a, b, open]);
    expect(tabs.selectedTab, b);
    // Closing it hides it until it opens again, after the selected tab.
    tabs.close(open);
    expect(tabs.hasOpenChat, isFalse);
    tabs.select(0);
    tabs.openOpenChat();
    expect(tabs.tabs, [a, open, b]);
    expect(tabs.selectedTab, open);
  });

  test('a kept session waits just before the open chat, unselected', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..openOpenChat();
    tabs.keep(b);
    expect(tabs.tabs, [a, b, open]);
    expect(tabs.selectedTab, open);
    tabs.select(0);
    tabs.keep(c);
    expect(tabs.tabs, [a, b, c, open]);
    expect(tabs.selectedTab, a);
  });

  test('Ctrl+Tab wraps through every tab', () {
    final tabs = DesktopTabs()
      ..openOpenChat()
      ..open(a);
    tabs.cycle(1);
    expect(tabs.selectedTab, open);
    tabs.cycle(-1);
    expect(tabs.selectedTab, a);
  });

  test('a docked window opens as the selected tab at its drop spot', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b);
    tabs.insert(c, 1);
    expect(tabs.tabs, [a, c, b]);
    expect(tabs.selectedTab, c);
    // Dropping one already open moves it there.
    tabs.insert(a, 3);
    expect(tabs.tabs, [c, b, a]);
    expect(tabs.selectedTab, a);
  });
}
