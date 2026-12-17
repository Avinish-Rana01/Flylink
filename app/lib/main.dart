import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as path;
import 'package:qr_flutter/qr_flutter.dart';

import 'hub.dart';
import 'link.dart' show privateIp;
import 'transfer.dart';
part 'dashboard.dart';
part 'pages.dart';
part 'pairing.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: Flylink()));
}

final hubProvider = ChangeNotifierProvider((_) => Hub()..initialize());
const blue = Color(0xff315ef6), mint = Color(0xff43e2bf);
const labels = ['Home', 'Transfer', 'Stream', 'History', 'Settings'];
const icons = [
  LucideIcons.house,
  LucideIcons.arrowLeftRight,
  LucideIcons.radio,
  LucideIcons.history,
  LucideIcons.settings2,
];
typedef I = LucideIcons;
const gap = SizedBox(height: 16), space = SizedBox(width: 12);
ThemeData theme(bool dark) {
  final cs =
      ColorScheme.fromSeed(
        seedColor: blue,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: dark ? const Color(0xff89a7ff) : blue,
        onPrimary: dark ? const Color(0xff0c1840) : Colors.white,
        surface: dark ? const Color(0xff182033) : Colors.white,
        onSurface: dark ? const Color(0xfff0f4fc) : const Color(0xff151f38),
        onSurfaceVariant: dark
            ? const Color(0xffa8b4ce)
            : const Color(0xff61708a),
        outlineVariant: dark
            ? const Color(0xff313b53)
            : const Color(0xffe1e7ef),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: dark
        ? const Color(0xff101626)
        : const Color(0xfff5f7fb),
    fontFamily: Platform.isWindows ? 'Segoe UI' : null,
    dividerColor: cs.outlineVariant,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(40, 44),
        shape: rounded(12),
        padding: const EdgeInsets.symmetric(horizontal: 18),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(40, 44),
        side: BorderSide(color: cs.outlineVariant),
        shape: rounded(12),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.onSurface.withValues(alpha: .035),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

RoundedRectangleBorder rounded(double n) =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(n));
TextStyle face(double n, [Color? c, FontWeight w = FontWeight.w600]) =>
    TextStyle(
      fontSize: n,
      fontWeight: w,
      letterSpacing: n >= 20 ? -.7 : 0,
      color: c,
      height: 1.32,
    );
String bytes(num n) {
  if (n < 1024) return '$n B';
  final i = (math.log(n) / math.ln2 / 10).floor().clamp(1, 4);
  return '${(n / math.pow(1024, i)).toStringAsFixed(1)} ${['B', 'KB', 'MB', 'GB', 'TB'][i]}';
}

class Flylink extends ConsumerWidget {
  const Flylink({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(hubProvider);
    return MaterialApp(
      title: 'Flylink',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: messenger,
      theme: theme(false),
      darkTheme: theme(true),
      themeMode: h.theme,
      home: Shell(h),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell(this.h, {super.key});
  final Hub h;
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  void repaint(VoidCallback action) => setState(action);
  bool hovering = false;
  int addressIndex = 0;
  String? _server;
  Hub get h => widget.h;
  ColorScheme get c => Theme.of(context).colorScheme;
  Color get mute => c.onSurfaceVariant;
  bool get dark => c.brightness == Brightness.dark;
  bool get wide => MediaQuery.sizeOf(context).width >= 860;
  Widget small(String s, {Color? color}) =>
      Text(s, style: face(13, color ?? mute, FontWeight.w400));
  Widget panel(Widget body, {double padding = 22}) => Container(
    width: double.infinity,
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border.all(color: c.outlineVariant),
      borderRadius: BorderRadius.circular(19),
    ),
    child: Material(type: MaterialType.transparency, child: body),
  );
  Widget badge(IconData icon, {Color? color, double size = 40}) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: (color ?? c.primary).withValues(alpha: .10),
      borderRadius: BorderRadius.circular(size * .31),
    ),
    child: Icon(icon, color: color ?? c.primary, size: size * .5),
  );
  Widget heading(String title, {Widget? end}) => Row(
    children: [
      Expanded(child: Text(title, style: face(17))),
      ?end,
    ],
  );
  Widget get logo => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xff568aff), Color(0xff2446ed)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(I.send, color: Colors.white, size: 21),
      ),
      space,
      Text('Flylink', style: face(23, null, FontWeight.w800)),
    ],
  );
  Widget nav(int i) {
    final selected = h.page == i;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? c.primary.withValues(alpha: .095)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => h.go(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
            child: Row(
              children: [
                Icon(icons[i], size: 20, color: selected ? c.primary : mute),
                space,
                Text(
                  labels[i],
                  style: face(
                    15,
                    selected ? c.primary : mute,
                    selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                const Spacer(),
                if (i == 2 && h.media.active)
                  const Icon(Icons.circle, color: mint, size: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget sidebar() => Container(
    width: 218,
    padding: const EdgeInsets.fromLTRB(16, 30, 16, 22),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border(right: BorderSide(color: c.outlineVariant)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(left: 12), child: logo),
        const SizedBox(height: 38),
        Expanded(
          child: ListView(children: [for (int i = 0; i < 4; i++) nav(i)]),
        ),
        nav(4),
        Divider(color: c.outlineVariant),
        gap,
        Row(
          children: [
            badge(h.computer ? I.monitor : I.smartphone),
            space,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    h.name,
                    overflow: TextOverflow.ellipsis,
                    style: face(13),
                  ),
                  small('This device'),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final pending = h.pairing;
    final title = pending ? 'Pair device' : labels[h.page];
    final screen = pending
        ? pairing()
        : switch (h.page) {
            0 => home(),
            1 => transfers(),
            2 => streamPage(),
            3 => activity(),
            _ => settings(),
          };
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): h.pick,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            h.sendNote,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (pending) h.disconnect();
        },
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: !pending && h.page == 0,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) {
              if (pending) {
                h.disconnect();
              } else {
                h.go(0);
              }
            }
          },
          child: Scaffold(
            bottomNavigationBar: wide || pending
                ? null
                : NavigationBar(
                    height: 70,
                    selectedIndex: h.page.clamp(0, 3),
                    onDestinationSelected: h.go,
                    indicatorColor: c.primary.withValues(alpha: .11),
                    destinations: [
                      for (int i = 0; i < 4; i++)
                        NavigationDestination(
                          icon: Icon(icons[i], size: 22),
                          selectedIcon: Icon(
                            icons[i],
                            size: 22,
                            color: c.primary,
                          ),
                          label: labels[i],
                        ),
                    ],
                  ),
            body: SafeArea(
              child: Row(
                children: [
                  if (wide) sidebar(),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            wide ? 36 : 18,
                            wide ? 28 : 14,
                            wide ? 36 : 18,
                            30,
                          ),
                          children: [
                            Row(
                              children: [
                                if (pending || (!wide && h.page == 4))
                                  IconButton(
                                    onPressed: pending
                                        ? h.disconnect
                                        : () => h.go(0),
                                    icon: const Icon(I.arrowLeft),
                                  ),
                                Expanded(
                                  child: !wide && title == 'Home'
                                      ? logo
                                      : Text(
                                          title,
                                          style: face(
                                            wide ? 28 : 22,
                                            null,
                                            FontWeight.w700,
                                          ),
                                        ),
                                ),
                                if (!pending) ...[
                                  IconButton(
                                    tooltip: dark
                                        ? 'Light theme'
                                        : 'Dark theme',
                                    onPressed: () => h.toggle(!dark),
                                    icon: Icon(dark ? I.sun : I.moon, size: 20),
                                  ),
                                  if (!wide)
                                    IconButton(
                                      tooltip: 'Settings',
                                      onPressed: () => h.go(4),
                                      icon: const Icon(I.settings2, size: 21),
                                    ),
                                  if (wide && !h.ready) ...[
                                    space,
                                    OutlinedButton.icon(
                                      onPressed: h.pair,
                                      icon: const Icon(I.plus, size: 17),
                                      label: const Text('Pair device'),
                                    ),
                                  ],
                                  if (h.ready)
                                    IconButton(
                                      tooltip: 'Disconnect',
                                      onPressed: h.disconnect,
                                      icon: const Icon(I.unplug, size: 20),
                                    ),
                                ],
                              ],
                            ),
                            SizedBox(height: wide ? 24 : 18),
                            if (h.loading) const LinearProgressIndicator(),
                            if (h.issue.isNotEmpty) ...[
                              Text(h.issue, style: face(14, c.error)),
                              gap,
                            ],
                            if (h.media.active && h.page != 2) ...[
                              ListTile(
                                tileColor: c.surface,
                                leading: const Icon(I.radio, color: mint),
                                title: Text('Streaming  ·  ${h.media.elapsed}'),
                                trailing: const Icon(I.chevronRight),
                                onTap: () => h.go(2),
                              ),
                              gap,
                            ],
                            if (h.link != null && !h.ready && !pending) ...[
                              FilledButton(
                                onPressed: h.pair,
                                child: Text(h.link!.status),
                              ),
                              gap,
                            ],
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 160),
                              child: KeyedSubtree(
                                key: ValueKey(title),
                                child: screen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
