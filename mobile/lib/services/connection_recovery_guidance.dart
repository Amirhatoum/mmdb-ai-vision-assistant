class ConnectionRecoveryGuidance {
  final String restored;
  final String exhausted;

  const ConnectionRecoveryGuidance({
    required this.restored,
    required this.exhausted,
  });

  factory ConnectionRecoveryGuidance.forLanguage(String language) {
    if (language.toLowerCase().startsWith('ar')) {
      return const ConnectionRecoveryGuidance(
        restored: 'تمت استعادة الاتصال المباشر.',
        exhausted: 'تعذّرت استعادة الاتصال المباشر. الكاميرا متوقفة. تحقّق من الخدمة وحاول مرة أخرى.',
      );
    }
    return const ConnectionRecoveryGuidance(
      restored: 'The live connection is restored.',
      exhausted: 'The live connection could not be restored. The camera is off. Check the backend and try again.',
    );
  }
}
