/// The line sent to the manager when the owner approves a mock version. Fixed English: it is read on the computer, whatever the phone's language.
String adminMockApprovalText(int mock, int? version) {
  final id = 'Mock-M-${mock.toString().padLeft(5, '0')}';
  return version == null ? 'Approved: $id' : 'Approved: $id version $version';
}

/// Whether [text] is one of the two lines the app writes itself (not typed).
bool adminIsMockLine(String text) =>
    text.startsWith('Approved: Mock-M-') ||
    text.startsWith('Approval taken back: Mock-M-');

/// The line sent when the owner takes that approval back. Fixed English, as above.
String adminMockTakeBackText(int mock, int? version) {
  final id = 'Mock-M-${mock.toString().padLeft(5, '0')}';
  return version == null
      ? 'Approval taken back: $id'
      : 'Approval taken back: $id version $version';
}
