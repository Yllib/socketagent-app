import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_theme.dart';
import '../services/chat_provider.dart';
import 'agent_call_overlay.dart';

/// The app while it still loads, when a call opened it: only the call, which
/// already works. The full app then takes over with the same call on top.
class CallStartup extends StatelessWidget {
  const CallStartup({super.key, required this.provider});

  final ChatProvider provider;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      builder: (context, child) => AgentCallOverlay(child: child!),
      home: const ColoredBox(color: Colors.black),
    ),
  );
}
