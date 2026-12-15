import 'package:flutter/material.dart';
import '../state/settings_controller.dart';
import '../state/workspace.dart';
import 'workspace_layout.dart';
import 'history_panel.dart';
import 'chat/chat_panel.dart';

class WorkspaceScreen extends StatelessWidget {
  const WorkspaceScreen(
    this.workspace, {
    super.key,
    this.mockProvider,
    this.settings,
  });
  final Workspace workspace;
  final Future<bool>? mockProvider;
  final SettingsController? settings;
  @override
  Widget build(BuildContext context) {
    final layout = WorkspaceLayout.of(context);
    return ListenableBuilder(
      listenable: workspace,
      builder: (context, _) {
        final navigation = HistoryPanel(
          workspace,
          layout: layout,
          settings: settings,
        );
        final header = AppBar(
          automaticallyImplyLeading: !layout.hasSidebar,
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
          title: Text(
            workspace.active.turns.isEmpty
                ? 'Nexus AI'
                : workspace.active.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          actions: [
            FutureBuilder<bool>(
              future: mockProvider,
              builder: (context, snapshot) => snapshot.data == true
                  ? const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(Icons.science_outlined, size: 16),
                        label: Text('Mock mode'),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        );
        final panel = ChatPanel(
          workspace,
          layout: layout,
          key: ValueKey(workspace.active.id),
        );
        return Scaffold(
          drawer: layout.hasSidebar
              ? null
              : Drawer(width: layout.drawerWidth, child: navigation),
          appBar: layout.hasSidebar ? null : header,
          body: SafeArea(
            child: Row(
              children: [
                if (layout.hasSidebar) ...[
                  SizedBox(
                    width: layout.sidebarWidth,
                    child: Material(
                      color: const Color(0xffeef2eb),
                      child: navigation,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: Column(
                    children: [
                      if (layout.hasSidebar)
                        SizedBox(height: kToolbarHeight, child: header),
                      const Divider(height: 1),
                      Expanded(child: panel),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
