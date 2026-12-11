import 'package:cloud_firestore/cloud_firestore.dart';

enum UserRole {
  admin,
  salesman;

  static UserRole fromName(String? v) => v == 'admin' ? UserRole.admin : UserRole.salesman;
  String get label => this == UserRole.admin ? 'Admin' : 'Salesman';
}

/// Profile document stored at `users/{uid}`; the uid matches Firebase Auth.
class AppUser {
  final String uid;
  final String name;
  final String email;
  final String? username;
  final String phone;
  final String? employeeId;
  final UserRole role;
  final bool active;
  final DateTime? createdAt;

  const AppUser({
    required this.uid,
    required this.name,
    required this.email,
    required this.role,
    this.username,
    this.phone = '',
    this.employeeId,
    this.active = true,
    this.createdAt,
  });

  bool get isAdmin => role == UserRole.admin;

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return AppUser(
      uid: doc.id,
      name: d['name'] as String? ?? '',
      email: d['email'] as String? ?? '',
      username: d['username'] as String?,
      phone: d['phone'] as String? ?? '',
      employeeId: d['employeeId'] as String?,
      role: UserRole.fromName(d['role'] as String?),
      active: d['active'] as bool? ?? false,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'email': email,
        'username': username,
        'phone': phone,
        'employeeId': employeeId,
        'role': role.name,
        'active': active,
      };
}
