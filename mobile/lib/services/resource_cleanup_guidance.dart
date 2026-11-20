class ResourceCleanupGuidance {
  final String displayMessage;
  final String spokenMessage;

  const ResourceCleanupGuidance({
    required this.displayMessage,
    required this.spokenMessage,
  });

  factory ResourceCleanupGuidance.forLanguage(String language) {
    if (language.toLowerCase().startsWith('ar')) {
      const message =
          'حدث خطأ أثناء إيقاف الموارد. جرت محاولة إيقاف الكاميرا والميكروفون. أغلق تطبيق إم إم دي بي فيجن إذا بقي مؤشر الخصوصية ظاهراً.';
      return const ResourceCleanupGuidance(
        displayMessage: message,
        spokenMessage: message,
      );
    }
    const message =
        'Resource cleanup reported an error. Camera and microphone release were still attempted. Close MMDB Vision if a privacy indicator remains active.';
    return const ResourceCleanupGuidance(
      displayMessage: message,
      spokenMessage: message,
    );
  }
}
