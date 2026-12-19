/// User model — represents an authenticated user.
class User {
  final String id;
  final String? organizationId;
  final String? organizationName;
  final String email;
  final String fullName;
  final String role;
  final String? phoneNumber;
  final bool active;

  /// Preferred notification language from the server. Null = unset (the
  /// user has not chosen; notifications fall back to English). Phase 5.
  final String? preferredLocale;
  final bool mustChangePassword;

  const User({
    required this.id,
    this.organizationId,
    this.organizationName,
    required this.email,
    required this.fullName,
    required this.role,
    this.phoneNumber,
    required this.active,
    this.preferredLocale,
    this.mustChangePassword = false,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as String,
      organizationId: json['organizationId'] as String?,
      organizationName: json['organizationName'] as String?,
      email: json['email'] as String,
      fullName: json['fullName'] as String? ?? json['name'] as String? ?? '',
      role: json['role'] as String? ?? 'USER',
      phoneNumber: json['phoneNumber'] as String?,
      active: json['active'] as bool? ?? json['isActive'] as bool? ?? true,
      preferredLocale: json['preferredLocale'] as String?,
      mustChangePassword: json['mustChangePassword'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'organizationId': organizationId,
    'organizationName': organizationName,
    'email': email,
    'fullName': fullName,
    'role': role,
    'phoneNumber': phoneNumber,
    'active': active,
    'preferredLocale': preferredLocale,
    'mustChangePassword': mustChangePassword,
  };

  User copyWith({bool? mustChangePassword}) {
    return User(
      id: id,
      organizationId: organizationId,
      organizationName: organizationName,
      email: email,
      fullName: fullName,
      role: role,
      phoneNumber: phoneNumber,
      active: active,
      preferredLocale: preferredLocale,
      mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    );
  }

  bool get isAdmin =>
      role == 'ADMIN' || role == 'SUPER_ADMIN' || role == 'ORG_ADMIN';
  bool get isSuperAdmin => role == 'SUPER_ADMIN';
  bool get isCustomer => role == 'CUSTOMER';
}
