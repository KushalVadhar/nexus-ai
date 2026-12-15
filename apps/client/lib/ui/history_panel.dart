import 'package:flutter/material.dart';
import '../models/conversation.dart';
import '../state/settings_controller.dart';
import '../state/workspace.dart';
import 'agent_screen.dart';
import 'codeatlas_screen.dart';
import 'settings_screen.dart';
import 'usage_analytics_view.dart';
import 'workspace_layout.dart';

class HistoryPanel extends StatefulWidget {
  const HistoryPanel(
    this.workspace, {
    super.key,
    required this.layout,
    this.settings,
  });
  final Workspace workspace;
  final WorkspaceLayout layout;
  final SettingsController? settings;

  @override
  State<HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<HistoryPanel> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> edit(
    BuildContext context,
    Conversation chat,
    String action,
  ) async {
    var name = chat.title;
    final deleting = action == 'Delete';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: widget.layout.gutter,
          vertical: 12,
        ),
        title: Text(
          deleting ? 'Delete this conversation?' : 'Rename conversation',
        ),
        content: deleting
            ? Text(chat.title)
            : TextFormField(
                initialValue: name,
                autofocus: true,
                maxLength: 80,
                onChanged: (s) => name = s,
                onFieldSubmitted: (_) => Navigator.pop(ctx, true),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(deleting ? 'Delete' : 'Save'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      if (deleting) {
        widget.workspace.remove(chat);
      } else {
        widget.workspace.rename(chat, name);
      }
    }
  }

  List<Conversation> get _filteredChats {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return widget.workspace.chats;
    return widget.workspace.chats.where((c) {
      if (c.title.toLowerCase().contains(q)) return true;
      return c.turns.any((t) => t.content.toLowerCase().contains(q));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    void close() {
      Scaffold.maybeOf(context)?.closeDrawer();
    }

    final chats = _filteredChats;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          Padding(
            padding: EdgeInsets.all(widget.layout.gutter),
            child: const Text(
              'Nexus AI',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FilledButton.icon(
              onPressed: () {
                widget.workspace.create();
                close();
              },
              icon: const Icon(Icons.add),
              label: const Text('New chat'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: OutlinedButton.icon(
              onPressed: () {
                close();
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: const Text('Usage & Token Analytics'),
                      ),
                      body: const UsageAnalyticsView(),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.toll_outlined, size: 18),
              label: const Text('Usage & Tokens'),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: OutlinedButton.icon(
              onPressed: () {
                close();
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Coding Agent')),
                      body: const AgentScreen(),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.smart_toy_outlined, size: 18),
              label: const Text('Coding Agent'),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: OutlinedButton.icon(
              onPressed: () {
                close();
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('CodeAtlas')),
                      body: const CodeAtlasScreen(),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.account_tree_outlined, size: 18),
              label: const Text('CodeAtlas'),
            ),
          ),
          if (widget.settings != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: OutlinedButton.icon(
                onPressed: () {
                  close();
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Settings')),
                        body: SettingsScreen(
                          settings: widget.settings!,
                          workspace: widget.workspace,
                        ),
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: const Text('Settings'),
              ),
            ),
          ],
          const SizedBox(height: 4),
          if (widget.workspace.chats.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'Search conversations',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 16, 8),
            child: Text('Conversations'),
          ),
          if (chats.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text('No matching conversations.'),
            ),
          for (final chat in chats)
            ListTile(
              selected: chat == widget.workspace.active,
              leading: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
              title: Text(
                chat.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                widget.workspace.select(chat);
                close();
              },
              trailing: PopupMenuButton<String>(
                tooltip: 'Conversation options',
                onSelected: (s) => edit(context, chat, s),
                itemBuilder: (_) => [
                  for (final s in ['Rename', 'Delete'])
                    PopupMenuItem(value: s, child: Text(s)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
