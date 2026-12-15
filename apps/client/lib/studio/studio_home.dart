import 'package:flutter/material.dart';
import 'arcade_art.dart';
import 'studio_api.dart';
import 'studio_controller.dart';

class StudioHome extends StatelessWidget {
  const StudioHome({
    super.key,
    required this.controller,
    required this.open,
    required this.navigate,
  });
  final StudioController controller;
  final void Function(String, Json?) open;
  final ValueChanged<String> navigate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final c = controller;
    Widget heading(String name) => Padding(
      padding: const EdgeInsets.only(top: 30, bottom: 15),
      child: Text(
        name,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 21,
          letterSpacing: -.5,
        ),
      ),
    );
    Widget choice(
      String id,
      String name,
      String description,
      IconData icon,
      Color tint,
    ) {
      final highlight = dark ? tint : Color.lerp(tint, Colors.black, .54)!;
      return Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: c.busy ? null : () => open(id, null),
          hoverColor: tint.withValues(alpha: .09),
          child: Padding(
            padding: const EdgeInsets.all(19),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tint.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, color: highlight, size: 24),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.north_east,
                      size: 19,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 15),
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: TextStyle(
                    height: 1.45,
                    color: colors.onSurfaceVariant,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 760;
        final cards = [
          choice(
            'review',
            'Code review',
            'Remove repeated lines and count TODOs in a simulated review.',
            Icons.code_rounded,
            mint,
          ),
          choice(
            'clean',
            'Clean up notes',
            'Paste messy notes and keep just one copy of each line.',
            Icons.auto_fix_high_outlined,
            lilac,
          ),
          choice(
            'json',
            'Format JSON',
            'Turn compact JSON into readable, sorted data.',
            Icons.data_object_rounded,
            sun,
          ),
        ];
        final heroText = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(
              TextSpan(
                children: const [
                  TextSpan(text: 'Build AI workflows.\n'),
                  TextSpan(
                    text: 'See every step.',
                    style: TextStyle(color: mint),
                  ),
                ],
              ),
              style: TextStyle(
                color: Colors.white,
                fontSize: compact
                    ? 31
                    : box.maxWidth < 1000
                    ? 38
                    : 48,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.5,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Connect steps on a canvas, run a sample, and see exactly where the result changes.',
              style: TextStyle(
                color: Color(0xffd4d6ea),
                fontSize: 16,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: mint,
                    foregroundColor: const Color(0xff062239),
                  ),
                  onPressed: c.busy ? null : () => open('demo', null),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Run a demo'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xff8286ac)),
                  ),
                  onPressed: c.busy ? null : () => open('blank', null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New workflow'),
                ),
              ],
            ),
          ],
        );
        return SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 16 : 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: ColoredBox(
                      color: const Color(0xff122447),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Align(
                              alignment: Alignment.bottomRight,
                              child: FractionallySizedBox(
                                widthFactor: compact ? 1 : .59,
                                heightFactor: compact ? .38 : 1,
                                child: const DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(0xff122447),
                                        Color(0xff55368f),
                                      ],
                                    ),
                                  ),
                                  child: ArcadeSky(),
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: compact
                                      ? Alignment.topCenter
                                      : Alignment.centerLeft,
                                  end: compact
                                      ? Alignment.bottomCenter
                                      : Alignment.centerRight,
                                  colors: const [
                                    Color(0xff122447),
                                    Color(0xff122447),
                                    Color(0x00191b39),
                                  ],
                                  stops: compact
                                      ? const [0, .58, .7]
                                      : const [0, .43, .68],
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              compact ? 20 : 38,
                              compact ? 24 : 36,
                              compact ? 20 : 38,
                              compact ? 160 : 36,
                            ),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: compact
                                    ? double.infinity
                                    : box.maxWidth * .47,
                              ),
                              child: heroText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  heading('Start with a template'),
                  if (compact)
                    for (final card in cards)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: card,
                      )
                  else
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, card) in cards.indexed) ...[
                            if (i > 0) const SizedBox(width: 16),
                            Expanded(child: card),
                          ],
                        ],
                      ),
                    ),
                  heading('Pick up where you left off'),
                  if (c.dirty || c.library.isEmpty)
                    ListTile(
                      leading: const Icon(Icons.edit_outlined),
                      title: Text(c.graph?['name'] ?? 'Workflow Studio'),
                      subtitle: Text(
                        c.dirty ? 'Unsaved changes' : 'Open the editor',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => navigate('Studio'),
                    ),
                  for (final w in c.library.take(5))
                    ListTile(
                      shape: Border(
                        bottom: BorderSide(color: colors.outlineVariant),
                      ),
                      leading: Icon(
                        Icons.account_tree_outlined,
                        color: colors.primary,
                      ),
                      title: Text(
                        w['name'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        "Version ${w['version']}${w['modified'] == null ? '' : '   /   ${w['modified'].toString().split('T').first}'}",
                      ),
                      trailing: const Icon(
                        Icons.arrow_forward_rounded,
                        size: 19,
                      ),
                      onTap: c.busy ? null : () => open('saved', w),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
