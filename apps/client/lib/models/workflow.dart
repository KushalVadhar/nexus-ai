enum Workflow {
  summary(
    'Summarize Text',
    'Paste the text to summarize',
    'Summarize the text in three concise bullet points. Preserve names, decisions, and deadlines.',
  ),
  draft(
    'Draft a Reply',
    'Paste a message or describe the follow-up',
    'Draft a concise, professional email using the request and relevant earlier messages. '
        'Preserve agreed decisions, owners, and deadlines. Avoid adding commitments.',
  ),
  explain(
    'Explain a Concept',
    'Enter a concept',
    'Explain the concept to a beginner, then give a concrete example and one question to check understanding.',
  );

  const Workflow(this.label, this.hint, this.instruction);
  final String label, hint, instruction;
  String prompt(String input) => '$instruction\n\n${input.trim()}';
}
