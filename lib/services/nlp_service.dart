class NLPService {
  static List<String> extractTags(String text) {
    final lowerText = text.toLowerCase();
    final Set<String> tags = {};

    final Map<String, List<String>> keywordMap = {
      '#work': ['work', 'meeting', 'office', 'boss', 'project', 'deadline', 'task', 'client'],
      '#idea': ['idea', 'think', 'create', 'thought', 'brainstorm', 'innovate', 'concept'],
      '#personal': ['home', 'buy', 'family', 'groceries', 'clean', 'personal', 'wife', 'husband', 'kids'],
      '#reminder': ['remind', 'remember', 'don\'t forget'],
      '#urgent': ['urgent', 'asap', 'important', 'critical', 'emergency'],
    };

    keywordMap.forEach((tag, keywords) {
      for (var word in keywords) {
        if (lowerText.contains(word)) {
          tags.add(tag);
          break;
        }
      }
    });

    // Extract explicitly spoken hashtags
    if (lowerText.contains("hashtag ")) {
      final words = lowerText.split(RegExp(r'\s+'));
      for (int i = 0; i < words.length - 1; i++) {
        if (words[i] == "hashtag") {
          final extractedTag = '#${words[i + 1].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}';
          if (extractedTag.length > 1) {
            tags.add(extractedTag);
          }
        }
      }
    }

    return tags.toList();
  }

  static bool isReminder(String text) {
    final lowerText = text.toLowerCase();
    return lowerText.contains("remind me") || lowerText.contains("reminder") || lowerText.contains("don't forget");
  }
}
