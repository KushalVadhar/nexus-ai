import 'package:flutter/material.dart';
import '../../state/workspace.dart';
import '../../models/workflow.dart';
import '../workspace_layout.dart';
import 'welcome_view.dart';
import 'message_list.dart';
import 'chat_composer.dart';

class ChatPanel extends StatefulWidget {
  const ChatPanel(this.workspace, {super.key, required this.layout});
  final Workspace workspace;
  final WorkspaceLayout layout;
  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final input = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  Workflow? workflow;
  int count = 0;
  String? lastFeedback;
  @override
  void initState() {
    super.initState();
    _followUpdates();
  }

  @override
  void didUpdateWidget(ChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _followUpdates();
  }

  void _followUpdates() {
    final c = widget.workspace.active;
    final feedback = c.pending ? c.preview : c.error;
    if (c.turns.length == count && lastFeedback == feedback) return;
    count = c.turns.length;
    lastFeedback = feedback;
    if (scroll.hasClients && scroll.position.extentAfter > 96) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void choose(Workflow value) {
    setState(() => workflow = value);
    focus.requestFocus();
  }

  void send() {
    final chat = widget.workspace.active;
    if (chat.pending || chat.error != null || input.text.trim().isEmpty) return;
    final content = workflow?.prompt(input.text) ?? input.text.trim();
    if (content.length > 8000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Shorten your message to fit the 8,000 character limit.',
          ),
        ),
      );
      return;
    }
    final wfLabel = workflow?.label;
    input.clear();
    setState(() => workflow = null);
    widget.workspace.send(content, workflow: wfLabel);
    focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.workspace.active, layout = widget.layout;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: WorkspaceLayout.readingWidth,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.workspace.storageNotice case final String notice)
                Text(notice),
              Expanded(
                child: c.turns.isEmpty
                    ? WelcomeView(layout: layout, choose: choose)
                    : MessageList(
                        layout: layout,
                        conversation: c,
                        scroll: scroll,
                        retry: () => widget.workspace.retry(c),
                        onRegenerate: () => widget.workspace.regenerate(c),
                        onEditAndResend: (turn, updated) =>
                            widget.workspace.editAndResend(c, turn, updated),
                      ),
              ),
              ChatComposer(
                layout: layout,
                input: input,
                focus: focus,
                workflow: workflow,
                hasMessages: c.turns.isNotEmpty,
                busy: c.pending || c.error != null,
                choose: choose,
                clearWorkflow: () => setState(() => workflow = null),
                send: send,
                stop: c.pending ? () => widget.workspace.stop(c) : null,
              ),
              SizedBox(height: layout.bottomGap),
            ],
          ),
        ),
      ),
    );
  }
}
