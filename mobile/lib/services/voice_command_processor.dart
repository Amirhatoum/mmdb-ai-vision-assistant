enum VoiceCommandAction {
  startAssistant,
  askVision,
  rememberObservation,
  forgetMemory,
  confirmMemoryDeletion,
  cancelMemoryDeletion,
  showMemories,
  searchMemory,
  readText,
  getLocation,
  repeatLastAnswer,
  stopSpeaking,
  stopAssistant,
  emergency,
}

class VoiceCommandResult {
  final VoiceCommandAction action;

  const VoiceCommandResult(this.action);
}

class VoiceCommandProcessor {
  static VoiceCommandResult process({
    required String question,
    required String language,
  }) {
    final normalized = _normalize(question);

    // A bare "stop" (or "وقف", "خلص", "بس") as the whole utterance stops the
    // current answer; "assistant stop" in either word order ends the session.
    if (const {
      'stop',
      'stop it',
      'enough',
      'وقف',
      'توقف',
      'خلص',
      'بس',
      'كفى',
      'بيكفي',
    }.contains(normalized)) {
      return const VoiceCommandResult(VoiceCommandAction.stopSpeaking);
    }

    // Start/stop the assistant are control commands: matched first and
    // tolerant of how Whisper writes short Lebanese or standard Arabic.
    final control = controlCommand(question);
    if (control != null) return VoiceCommandResult(control);

    if (normalized == 'sos' ||
        _containsAny(normalized, const [
          'emergency',
          'call for help',
          'i need help',
          'i fell',
          'call my caregiver',
          'طواري',
          'النجدة',
          'نجدة',
          'ساعدوني',
          'بدي مساعدة',
          'وقعت',
          'اسعاف',
          'اتصل بالمسوول',
        ])) {
      return const VoiceCommandResult(VoiceCommandAction.emergency);
    }

    if (_containsAny(normalized, const [
      'start assistant',
      'start the assistant',
      'activate assistant',
      'ابدأ المساعد',
      'شغل المساعد',
      'بلش المساعد',
      'افتح المساعد',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.startAssistant);
    }

    if (_containsAny(normalized, const [
      'remember this',
      'save this observation',
      'save what i see',
      'تذكر هذا',
      'تذكر هيدا',
      'احفظ هذه الملاحظة',
      'احفظ هيدا',
      'خزن هيدا',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.rememberObservation);
    }

    if (_containsAny(normalized, const [
      'forget this memory',
      'delete this memory',
      'delete my last memory',
      'forget my last memory',
      'انس هذه الذكرى',
      'انسى هذه الذكرى',
      'احذف هذه الذكرى',
      'امسح هالذكرى',
      'احذف اخر ذكرى',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.forgetMemory);
    }

    if (_containsAny(normalized, const [
      'confirm delete',
      'yes delete it',
      'delete it now',
      'نعم احذفها',
      'اكد الحذف',
      'احذفها الان',
      'ايه امسحها',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.confirmMemoryDeletion);
    }

    if (_containsAny(normalized, const [
      'cancel delete',
      'do not delete it',
      'keep this memory',
      'الغ الحذف',
      'لا تحذفها',
      'خليها',
      'احتفظ بالذكرى',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.cancelMemoryDeletion);
    }

    if (_containsAny(normalized, const [
      'show my memories',
      'open my memories',
      'show saved pictures',
      'open saved pictures',
      'show my saved photos',
      'show my photos',
      'open my photos',
      'show saved photos',
      '\u0627\u0639\u0631\u0636 \u0630\u0643\u0631\u064a\u0627\u062a\u064a',
      '\u0627\u0641\u062a\u062d \u0630\u0643\u0631\u064a\u0627\u062a\u064a',
      '\u0627\u0639\u0631\u0636 \u0627\u0644\u0635\u0648\u0631 \u0627\u0644\u0645\u062d\u0641\u0648\u0638\u0629',
      '\u0641\u0631\u062c\u064a\u0646\u064a \u0627\u0644\u0635\u0648\u0631 \u0627\u0644\u0645\u062d\u0641\u0648\u0638\u0629',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.showMemories);
    }

    if (_containsAny(normalized, const [
      'what did i see',
      'what did we see',
      'what did you see',
      'do you remember',
      'did you see my',
      'last saved',
      'last photo i saved',
      'بتتذكر',
      'تتذكر',
      'بتذكر',
      'فاكر',
      'اخر صورة',
      'لما شفت',
      'شو حفظت',
      'where did i last see',
      'what was there earlier',
      'earlier observation',
      'describe my last saved picture',
      'find my',
      'saved picture',
      '\u0635\u0641 \u0627\u062e\u0631 \u0635\u0648\u0631\u0629 \u0645\u062d\u0641\u0648\u0638\u0629',
      '\u0627\u0628\u062d\u062b \u0639\u0646 \u0635\u0648\u0631\u0629',
      'ماذا رأيت',
      'أين رأيت',
      'وين شفت',
      'شو شفت',
      'آخر مرة',
      'مبارح',
      'في السابق',
      '\u0634\u0648 \u0643\u0646\u062a \u0634\u0627\u064a\u0641',
      '\u0642\u0628\u0644 \u0634\u0648\u064a',
      '\u0642\u0628\u0644 \u0642\u0644\u064a\u0644',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.searchMemory);
    }

    if (_containsAny(normalized, const [
      'stop speaking',
      'quiet',
      'be quiet',
      'silence',
      'توقف عن الكلام',
      'وقف الحكي',
      'أوقف الصوت',
      'اصمت',
      'اسكت',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.stopSpeaking);
    }

    if (_containsAny(normalized, const [
      'repeat',
      'say that again',
      'explain that again',
      'what did you say',
      'أعد',
      'كرر',
      'قل ذلك مجدداً',
      'اشرح ذلك مرة أخرى',
      '\u0641\u064a\u0643 \u062a\u0639\u064a\u062f',
      '\u062a\u0639\u064a\u062f \u0627\u0644\u062c\u0648\u0627\u0628',
      '\u0639\u064a\u062f \u0627\u0644\u062c\u0648\u0627\u0628',
      '\u0627\u0639\u062f \u0627\u0644\u062c\u0648\u0627\u0628',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.repeatLastAnswer);
    }

    if (_containsAny(normalized, const [
      'read',
      'text',
      'sign',
      'اقرأ',
      'اقرالي',
      'النص',
      'هالنص',
      'اللافتة',
      '\u0634\u0648 \u0645\u0643\u062a\u0648\u0628',
      '\u0645\u0627\u0630\u0627 \u0645\u0643\u062a\u0648\u0628',
      '\u0645\u0627 \u0627\u0644\u0645\u0643\u062a\u0648\u0628',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.readText);
    }

    if (_containsAny(normalized, const [
      'where am i',
      'my location',
      'location',
      'أين أنا',
      'وين انا',
      'موقعي',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.getLocation);
    }

    if (_containsAny(normalized, const [
      'stop assistant',
      'stop the assistant',
      'assistant stop',
      'assistant turn off',
      'assistant shut down',
      'المساعد وقف',
      'المساعد اوقف',
      'المساعد سكر',
      'المساعد طفي',
      'shut down assistant',
      'shut down the assistant',
      'shutdown assistant',
      'shutdown the assistant',
      'shut the assistant down',
      'turn off assistant',
      'turn off the assistant',
      'turn the assistant off',
      'close assistant',
      'end assistant',
      'end the session',
      'stop camera',
      'stop the camera',
      'turn off camera',
      'turn off the camera',
      'turn the camera off',
      'أوقف المساعد',
      'وقف المساعد',
      'سكر المساعد',
      'طفي المساعد',
      'أوقف الكاميرا',
      'وقف الكاميرا',
      'طفي الكاميرا',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.stopAssistant);
    }

    return const VoiceCommandResult(VoiceCommandAction.askVision);
  }

  static final RegExp _assistantWord = RegExp(
    r'^(و|ف)?(يا|ل|ال|لل|بال)?مساعد(ه|ي|تي|نا|ك)?$',
  );
  static final RegExp _cameraWord = RegExp(r'^(و|ف)?(ال|بال)?كاميرا$');
  static const Set<String> _assistantTransliterations = {
    'اسيستنت',
    'اسستنت',
    'اسيستانت',
    'اسستانت',
    'اسيستينت',
    'assistant',
  };
  static const Set<String> _startVerbs = {
    'بلش',
    'بلشي',
    'بلّش',
    'ابدا',
    'ابدي',
    'ابدء',
    'بدا',
    'ابدئي',
    'شغل',
    'شغلي',
    'تشغيل',
    'شغلو',
    'افتح',
    'افتحي',
    'فعل',
    'فعلي',
    'تفعيل',
    'قوم',
    'قومي',
    'ستارت',
    'start',
  };
  static const Set<String> _stopVerbs = {
    'وقف',
    'وقفي',
    'اوقف',
    'اوقفي',
    'توقف',
    'توقفي',
    'ايقاف',
    'وقفو',
    'طفي',
    'طفيه',
    'طفيلي',
    'اطفي',
    'اطفا',
    'اطفء',
    'اطفئ',
    'سكر',
    'سكري',
    'سكرو',
    'اسكر',
    'اغلق',
    'اقفل',
    'قفل',
    'سكير',
    'ستوب',
    'stop',
  };

  /// Start or stop for short utterances such as "بلّش المساعد",
  /// "شغلي المساعدة", "وقّف المساعد", "طفي المساعد", "سكّر المساعد", "أوقف
  /// الكاميرا", also when Whisper writes Persian letter forms or the English
  /// words in Arabic letters. Returns null for anything else (including
  /// longer questions that merely mention the assistant).
  static VoiceCommandAction? controlCommand(String utterance) {
    final tokens = _normalizeLoose(utterance).split(' ')
      ..removeWhere(
        (token) => token.isEmpty || token == 'يا' || token == 'please',
      );
    if (tokens.isEmpty || tokens.length > 5) return null;
    final hasTarget = tokens.any(
      (token) =>
          _assistantWord.hasMatch(token) ||
          _cameraWord.hasMatch(token) ||
          _assistantTransliterations.contains(token),
    );
    if (!hasTarget) return null;
    for (final token in tokens) {
      final bare = token.startsWith('و') && token.length > 3
          ? token.substring(1)
          : token;
      if (_stopVerbs.contains(token) || _stopVerbs.contains(bare)) {
        return VoiceCommandAction.stopAssistant;
      }
      if (_startVerbs.contains(token) || _startVerbs.contains(bare)) {
        // The camera alone never starts the session by voice ("افتح
        // الكاميرا" is ambiguous); the assistant word is required.
        final names = tokens.any(
          (t) =>
              _assistantWord.hasMatch(t) ||
              _assistantTransliterations.contains(t),
        );
        return names ? VoiceCommandAction.startAssistant : null;
      }
    }
    return null;
  }

  static String _normalizeLoose(String value) => _normalize(
    value
        .replaceAll('ک', 'ك')
        .replaceAll('ی', 'ي')
        .replaceAll('ۀ', 'ه')
        .replaceAll('ہ', 'ه')
        .replaceAll('\u0651', ''),
  ).replaceAll('ة', 'ه');

  static bool _containsAny(String value, List<String> candidates) {
    final padded = ' $value ';
    return candidates.any(
      (candidate) => padded.contains(' ${_normalize(candidate)} '),
    );
  }

  static String _normalize(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\u0640\u064b-\u065f\u0670]'), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      // Arabic punctuation (، ؛ ؟ ٪ ۔) sits inside the Arabic block, so it
      // must be removed explicitly or "شو مكتوب؟" never matches a command.
      .replaceAll(RegExp(r'[\u060c\u061b\u061f\u066a-\u066d\u06d4]'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
}
