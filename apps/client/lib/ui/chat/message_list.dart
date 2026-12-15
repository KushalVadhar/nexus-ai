import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/conversation.dart';
import '../workspace_layout.dart';

class MessageList extends StatelessWidget {
  const MessageList({
    super.key,
    required this.conversation,
    required this.scroll,
    required this.retry,
    required this.layout,
    this.onRegenerate,
    this.onEditAndResend,
  });
  final Conversation conversation;
  final WorkspaceLayout layout;
  final ScrollController scroll;
  final VoidCallback retry;
  final VoidCallback? onRegenerate;
  final void Function(Turn userTurn, String updated)? onEditAndResend;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), c = conversation;
    final lastTurn = c.turns.isEmpty ? null : c.turns.last;
    return ListView(
      controller: scroll,
      padding: EdgeInsets.symmetric(vertical: layout.verticalGap),
      children: [
        for (final turn in c.turns)
          _Message(
            turn,
            width: layout.messageWidth,
            key: ValueKey(turn.id),
            canRegenerate:
                !c.pending &&
                turn == lastTurn &&
                turn.role == 'assistant' &&
                c.turns.length >= 2 &&
                onRegenerate != null,
            onRegenerate: onRegenerate,
            onEditAndResend:
                !c.pending && turn.role == 'user' && onEditAndResend != null
                ? (updated) => onEditAndResend!(turn, updated)
                : null,
          ),
        if (c.preview.isNotEmpty)
          _Message(
            Turn('assistant', c.preview, id: 'preview'),
            width: layout.messageWidth,
          )
        else if (c.pending)
          const _GeneratingReply(),
        if (c.error case final String error)
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(error, style: TextStyle(color: t.colorScheme.error)),
                TextButton(onPressed: retry, child: const Text('Retry')),
              ],
            ),
          ),
      ],
    );
  }
}

class _GeneratingReply extends StatelessWidget {
  const _GeneratingReply();
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: const Row(
      children: [
        SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        SizedBox(width: 10),
        Text('Generating reply…'),
      ],
    ),
  );
}

class _ContentPart {
  const _ContentPart({required this.text, this.language, required this.isCode});
  final String text;
  final String? language;
  final bool isCode;
}

List<_ContentPart> _parseContent(String raw) {
  final parts = <_ContentPart>[];
  final fence = RegExp(r'```([a-zA-Z0-9_+-]*)\n([\s\S]*?)```');
  var index = 0;
  for (final match in fence.allMatches(raw)) {
    if (match.start > index) {
      final prose = raw.substring(index, match.start).trim();
      if (prose.isNotEmpty) {
        parts.add(_ContentPart(text: prose, isCode: false));
      }
    }
    final lang = (match.group(1) ?? '').trim();
    final code = (match.group(2) ?? '').trimRight();
    parts.add(
      _ContentPart(
        text: code,
        language: lang.isEmpty ? 'code' : lang,
        isCode: true,
      ),
    );
    index = match.end;
  }
  if (index < raw.length) {
    final tail = raw.substring(index).trim();
    if (tail.isNotEmpty) {
      parts.add(_ContentPart(text: tail, isCode: false));
    }
  }
  if (parts.isEmpty) {
    parts.add(_ContentPart(text: raw, isCode: false));
  }
  return parts;
}

class _Message extends StatelessWidget {
  const _Message(
    this.turn, {
    super.key,
    required this.width,
    this.canRegenerate = false,
    this.onRegenerate,
    this.onEditAndResend,
  });
  final double width;
  final Turn turn;
  final bool canRegenerate;
  final VoidCallback? onRegenerate;
  final ValueChanged<String>? onEditAndResend;

  Future<void> _copy(BuildContext context, String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied to clipboard'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _editDialog(BuildContext context) async {
    final ctrl = TextEditingController(text: turn.content);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit & resend message'),
        content: TextField(
          controller: ctrl,
          maxLines: 5,
          minLines: 2,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Resend'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated != null && updated.trim().isNotEmpty) {
      onEditAndResend?.call(updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), user = turn.role == 'user';
    final parts = _parseContent(turn.content);
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: width),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: user ? t.colorScheme.secondaryContainer : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: user
                ? t.colorScheme.secondaryContainer
                : t.colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  user
                      ? 'You'
                      : turn.stopped
                      ? 'Nexus AI (stopped)'
                      : 'Nexus AI',
                  style: t.textTheme.labelMedium?.copyWith(
                    color: t.colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  tooltip: 'Copy message',
                  icon: const Icon(Icons.copy_outlined, size: 15),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => _copy(context, turn.content, 'Message'),
                ),
                if (onEditAndResend != null)
                  IconButton(
                    tooltip: 'Edit and resend',
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => _editDialog(context),
                  ),
                if (canRegenerate)
                  IconButton(
                    tooltip: 'Regenerate response',
                    icon: const Icon(Icons.refresh, size: 15),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: onRegenerate,
                  ),
              ],
            ),
            const SizedBox(height: 5),
            for (final part in parts)
              if (part.isCode)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xff1e2421),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            part.language ?? 'code',
                            style: t.textTheme.labelSmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                          InkWell(
                            onTap: () => _copy(context, part.text, 'Code'),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.copy,
                                    size: 13,
                                    color: Colors.white70,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Copy code',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        part.text,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          height: 1.4,
                          color: Color(0xffeef2eb),
                        ),
                      ),
                    ],
                  ),
                )
              else
                SelectableText(
                  part.text,
                  style: t.textTheme.bodyLarge?.copyWith(height: 1.45),
                ),
          ],
        ),
      ),
    );
  }
}
