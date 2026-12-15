import 'package:flutter/material.dart';
import '../../models/workflow.dart';
import '../workspace_layout.dart';
import 'workflow_icon.dart';

class WelcomeView extends StatelessWidget {
  const WelcomeView({super.key, required this.layout, required this.choose});
  final WorkspaceLayout layout;
  final ValueChanged<Workflow> choose;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: t.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Icon(
                  Icons.forum_outlined,
                  size: 32,
                  color: t.colorScheme.primary,
                ),
              ),
            ),
            SizedBox(height: layout.verticalGap),
            Text(
              'What can I help you with?',
              textAlign: TextAlign.center,
              style: t.textTheme.headlineMedium?.copyWith(
                fontSize: layout.headingSize,
                fontWeight: FontWeight.w600,
                letterSpacing: -1,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final action in Workflow.values)
                  ActionChip(
                    avatar: Icon(workflowIcon(action), size: 17),
                    label: Text(action.label),
                    onPressed: () => choose(action),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
