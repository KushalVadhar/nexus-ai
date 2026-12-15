import 'package:flutter/material.dart';
import '../../models/workflow.dart';

IconData workflowIcon(Workflow action) => switch (action) {
  Workflow.summary => Icons.subject_rounded,
  Workflow.draft => Icons.edit_outlined,
  Workflow.explain => Icons.lightbulb_outline_rounded,
};
