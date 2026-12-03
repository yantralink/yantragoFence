import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/network/api_client.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/models/machine.dart';

/// Machine list provider — fetches machines for the current user.
///
/// Watches [currentUserProvider] so the list is re-fetched whenever the
/// authenticated user changes (login / logout / token refresh).
/// Per AGENTS.md rule 7: organization_id comes from JWT, never from request body.
/// Backend returns a paginated response: { "content": [...], ... }
final machineListProvider = FutureProvider<List<Machine>>((ref) async {
  // Re-fetch when the authenticated user changes
  final user = ref.watch(currentUserProvider);
  if (user == null) return [];

  final dio = ref.watch(apiClientProvider);

  // The backend answers with a Spring Page. Fetch every page so the
  // summary counts and the list cover the whole fleet, not just the
  // default first page of 20.
  final machines = <Machine>[];
  const pageSize = 100;
  const maxPages = 50;
  var page = 0;
  while (page < maxPages) {
    final response = await dio.get(
      '/api/v1/machines',
      queryParameters: {'page': page, 'size': pageSize},
    );
    final data = response.data;
    // Handle paginated response { "content": [...] } or plain list
    final List<dynamic> list = data is Map<String, dynamic>
        ? data['content'] as List
        : data as List;
    machines.addAll(
      list.map((m) => Machine.fromJson(m as Map<String, dynamic>)),
    );
    if (data is! Map<String, dynamic>) return machines;
    final totalElements = (data['totalElements'] as num?)?.toInt();
    final totalPages = (data['totalPages'] as num?)?.toInt();
    final last = data['last'] == true;
    if (last ||
        (totalElements != null && machines.length >= totalElements) ||
        (totalPages != null && page + 1 >= totalPages) ||
        list.isEmpty) {
      return machines;
    }
    page++;
  }
  return machines;
});

/// Machine detail provider — fetches a single machine by ID.
/// Watches [currentUserProvider] so detail is re-fetched on user change.
final machineDetailProvider = FutureProvider.family<Machine, String>((
  ref,
  id,
) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) {
    throw StateError('Not authenticated');
  }

  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/api/v1/machines/$id');
  return Machine.fromJson(response.data as Map<String, dynamic>);
});
