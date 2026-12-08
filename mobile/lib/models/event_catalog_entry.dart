/// Notification event catalog entry — one configurable notification type.
///
/// Matches the backend `GET /api/v1/notifications/preferences/catalog`
/// response (EventCatalogDto). The catalog is the source of truth for which
/// notification types exist; preference rows only store user overrides.
class EventCatalogEntry {
  final String eventType;
  final String displayName;
  final String description;
  final List<String> channels;

  const EventCatalogEntry({
    required this.eventType,
    required this.displayName,
    required this.description,
    required this.channels,
  });

  factory EventCatalogEntry.fromJson(Map<String, dynamic> json) {
    return EventCatalogEntry(
      eventType: json['eventType'] as String,
      displayName: json['displayName'] as String? ?? '',
      description: json['description'] as String? ?? '',
      channels: (json['channels'] as List? ?? const [])
          .map((c) => c as String)
          .toList(),
    );
  }
}
