import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';

/// Append-only activity log (`audit_logs`). Rules forbid update/delete and
/// require `userId` to equal the signed-in user, so entries can't be forged.
class AuditService {
  AuditService(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('audit_logs');

  /// Builds the log document; callers may add it to their own batch so the
  /// change and its audit entry are committed atomically.
  Map<String, dynamic> entry({
    required AppUser actor,
    required String action,
    required String entityType,
    required String entityId,
    required String summary,
    Map<String, dynamic>? before,
    Map<String, dynamic>? after,
  }) =>
      {
        'action': action,
        'entityType': entityType,
        'entityId': entityId,
        'summary': summary,
        'before': before,
        'after': after,
        'userId': actor.uid,
        'userName': actor.name,
        'userRole': actor.role.name,
        'at': FieldValue.serverTimestamp(),
      };

  void addToBatch(WriteBatch batch, Map<String, dynamic> entry) => batch.set(_col.doc(), entry);

  void addToTransaction(Transaction tx, Map<String, dynamic> entry) => tx.set(_col.doc(), entry);

  /// Admin: entries in [from, to), newest first.
  Stream<List<AuditEntry>> between(DateTime from, DateTime to, {int limit = 1500}) => _col
      .where('at', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
      .where('at', isLessThan: Timestamp.fromDate(to))
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots()
      .map((q) => q.docs.map(AuditEntry.fromDoc).toList());

  /// Returns only the keys whose values differ, as `(before, after)`.
  static (Map<String, dynamic>, Map<String, dynamic>) diff(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) {
    final b = <String, dynamic>{};
    final a = <String, dynamic>{};
    for (final key in {...before.keys, ...after.keys}) {
      if (before[key] != after[key]) {
        b[key] = before[key];
        a[key] = after[key];
      }
    }
    return (b, a);
  }
}

/// One audit log entry, as read back for the Audit Logs screen.
class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.action,
    required this.entityType,
    required this.entityId,
    required this.summary,
    required this.userId,
    required this.userName,
    required this.userRole,
    required this.at,
    this.before,
    this.after,
  });

  final String id;
  final String action;
  final String entityType;
  final String entityId;
  final String summary;
  final String userId;
  final String userName;
  final String userRole;
  final DateTime? at;
  final Map<String, dynamic>? before;
  final Map<String, dynamic>? after;

  factory AuditEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    Map<String, dynamic>? m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
    return AuditEntry(
      id: doc.id,
      action: d['action'] as String? ?? '',
      entityType: d['entityType'] as String? ?? '',
      entityId: d['entityId'] as String? ?? '',
      summary: d['summary'] as String? ?? '',
      userId: d['userId'] as String? ?? '',
      userName: d['userName'] as String? ?? '',
      userRole: d['userRole'] as String? ?? '',
      at: (d['at'] as Timestamp?)?.toDate(),
      before: m(d['before']),
      after: m(d['after']),
    );
  }

  /// "invoice.create" -> "Create"; "product.price_change" -> "Price change".
  String get verb {
    final v = action.contains('.') ? action.substring(action.indexOf('.') + 1) : action;
    final t = v.replaceAll('_', ' ').replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]!.toLowerCase()}');
    return t.isEmpty ? '' : t[0].toUpperCase() + t.substring(1);
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return summary.toLowerCase().contains(s) || action.toLowerCase().contains(s) || userName.toLowerCase().contains(s);
  }
}
