import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/workflow.dart';
import '../workspace_layout.dart';
import 'workflow_icon.dart';

class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.layout,
    required this.input,
    required this.focus,
    required this.workflow,
    required this.hasMessages,
    required this.busy,
    required this.choose,
    required this.clearWorkflow,
    required this.send,
    required this.stop,
  });
  final WorkspaceLayout layout;
  final TextEditingController input;
  final FocusNode focus;
  final Workflow? workflow;
  final bool hasMessages, busy;
  final ValueChanged<Workflow> choose;
  final VoidCallback clearWorkflow, send;
  final VoidCallback? stop;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasMessages || workflow != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: PopupMenuButton<Workflow>(
                    tooltip: 'Choose workflow',
                    onSelected: choose,
                    itemBuilder: (_) => [
                      for (final action in Workflow.values)
                        PopupMenuItem(value: action, child: Text(action.label)),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            workflow == null
                                ? Icons.tune_rounded
                                : workflowIcon(workflow!),
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              workflow?.label ?? 'Workflows',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.expand_more, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
                if (workflow != null)
                  IconButton(
                    tooltip: 'Clear workflow',
                    onPressed: clearWorkflow,
                    icon: const Icon(Icons.close, size: 16),
                  ),
              ],
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: t.colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 5, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Focus(
                    onKeyEvent: (_, event) {
                      if (event.logicalKey != LogicalKeyboardKey.enter ||
                          HardwareKeyboard.instance.isShiftPressed ||
                          !input.value.composing.isCollapsed) {
                        return KeyEventResult.ignored;
                      }
                      if (!kIsWeb &&
                          !HardwareKeyboard.instance.isControlPressed) {
                        return KeyEventResult.ignored;
                      }
                      if (event is KeyDownEvent) send();
                      return KeyEventResult.handled;
                    },
                    child: TextField(
                      controller: input,
                      focusNode: focus,
                      minLines: 1,
                      maxLines: layout.composerLines,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: workflow?.hint ?? 'Message Nexus AI',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                if (stop != null)
                  IconButton.filled(
                    tooltip: 'Stop reply',
                    onPressed: stop,
                    icon: const Icon(Icons.stop_rounded),
                  )
                else
                  ValueListenableBuilder(
                    valueListenable: input,
                    builder: (_, value, _) => IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: value.text.trim().isEmpty || busy
                          ? null
                          : send,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
