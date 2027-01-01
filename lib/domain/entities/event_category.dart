import 'package:meta/meta.dart';

@immutable
class EventCategory {
  const EventCategory({
    required this.id,
    required this.name,
    required this.color,
    this.sortOrder = 0,
    this.parentId,
  });

  final String id;
  final String name;

  /// ARGB color.
  final int color;
  final int sortOrder;

  /// The category it is in; null for a main one. One level only.
  final String? parentId;

  @override
  bool operator ==(Object other) =>
      other is EventCategory &&
      other.id == id &&
      other.name == name &&
      other.color == color &&
      other.sortOrder == sortOrder &&
      other.parentId == parentId;

  @override
  int get hashCode => Object.hash(id, name, color, sortOrder, parentId);
}
