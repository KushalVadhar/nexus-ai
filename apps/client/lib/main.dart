import 'package:flutter/material.dart';
import 'app/nexus_app.dart';
import 'data/chat_api.dart';
import 'data/history_store.dart';
import 'state/settings_controller.dart';
import 'state/workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final workspace = Workspace(HistoryStore());
  final settings = SettingsController();
  await Future.wait([workspace.load(), settings.load()]);
  workspace.optimizationMode = settings.optimizationMode;
  runApp(
    NexusApp(workspace, mockProvider: isMockProvider(), settings: settings),
  );
}
