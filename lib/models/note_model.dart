import 'package:uuid/uuid.dart';

class Note {
  final String id;
  final String text;
  final String? summary;
  final DateTime date;
  final List<String> tags;
  final bool isReminder;

  Note({
    String? id,
    required this.text,
    this.summary,
    required this.date,
    required this.tags,
    required this.isReminder,
  }) : id = id ?? const Uuid().v4();

  Note copyWith({
    String? id,
    String? text,
    String? summary,
    DateTime? date,
    List<String>? tags,
    bool? isReminder,
  }) {
    return Note(
      id: id ?? this.id,
      text: text ?? this.text,
      summary: summary ?? this.summary,
      date: date ?? this.date,
      tags: tags ?? this.tags,
      isReminder: isReminder ?? this.isReminder,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'summary': summary,
        'date': date.toIso8601String(),
        'tags': tags,
        'isReminder': isReminder,
      };

  factory Note.fromJson(Map<String, dynamic> json) => Note(
        id: json['id'],
        text: json['text'],
        summary: json['summary'],
        date: DateTime.parse(json['date']),
        tags: List<String>.from(json['tags']),
        isReminder: json['isReminder'] ?? false,
      );
}
