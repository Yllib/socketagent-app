import 'package:app/services/desktop_workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a = DesktopTab('s', 'a');
  const b = DesktopTab('s', 'b');
  const c = DesktopTab('s', 'c');

  test('a new tab opens after the selected one and is selected', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b);
    expect(tabs.tabs, [a, b]);
    expect(tabs.selectedTab, b);
    tabs.select(1);
    tabs.open(c);
    expect(tabs.tabs, [a, c, b]);
    expect(tabs.selectedTab, c);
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
      ..open(a)
      ..open(b)
      ..open(c)
      ..select(2);
    tabs.close(b);
    expect(tabs.selectedTab, c);
    tabs.close(c);
    expect(tabs.selectedTab, a);
    tabs.close(a);
    expect(tabs.selected, 0);
    expect(tabs.isEmpty, isTrue);
  });

  test('a kept session waits in a tab without taking the selection', () {
    final tabs = DesktopTabs()..open(a);
    tabs.keep(b);
    expect(tabs.tabs, [b, a]);
    expect(tabs.selectedTab, a);
    tabs.selectMain();
    tabs.keep(c);
    expect(tabs.selected, 0);
  });

  test('Ctrl+Tab wraps through the open chat and every tab', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b);
    tabs.cycle(1);
    expect(tabs.selected, 0);
    tabs.cycle(-1);
    expect(tabs.selectedTab, b);
  });

  test('reordering keeps the selected tab selected', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b)
      ..open(c)
      ..select(1);
    tabs.reorder(0, 2);
    expect(tabs.tabs, [b, c, a]);
    expect(tabs.selectedTab, a);
  });

  test('a docked window opens as the selected tab at its drop spot', () {
    final tabs = DesktopTabs()
      ..open(a)
      ..open(b);
    expect(tabs.tabs, [a, b]);
    tabs.insert(c, 1);
    expect(tabs.tabs, [a, c, b]);
    expect(tabs.selectedTab, c);
    // Dropping one already open moves it there.
    tabs.insert(a, 3);
    expect(tabs.tabs, [c, b, a]);
    expect(tabs.selectedTab, a);
  });
}
