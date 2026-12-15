import 'package:flutter/material.dart';
import '../state/settings_controller.dart';
import '../state/workspace.dart';
import '../ui/workspace_screen.dart';
import '../studio/studio_screen.dart';
import 'theme.dart';

class NexusApp extends StatelessWidget {
  const NexusApp(this.workspace, {super.key, this.mockProvider, this.settings});
  final Workspace workspace;
  final Future<bool>? mockProvider;
  final SettingsController? settings;

  @override
  Widget build(BuildContext context) {
    Widget buildApp(ThemeMode mode) => MaterialApp(
      title: 'Nexus AI',
      debugShowCheckedModeBanner: false,
      theme: nexusTheme,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff167769),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: mode,
      home: StudioScreen(
        playground: WorkspaceScreen(
          workspace,
          mockProvider: mockProvider,
          settings: settings,
        ),
      ),
    );

    if (settings == null) return buildApp(ThemeMode.system);
    return ListenableBuilder(
      listenable: settings!,
      builder: (_, _) => buildApp(settings!.themeMode),
    );
  }
}
