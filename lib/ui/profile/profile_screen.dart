import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/validators.dart';
import '../../providers/session_provider.dart';
import '../../services/user_repository.dart';
import '../widgets/common.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _profileForm = GlobalKey<FormState>();
  final _pwForm = GlobalKey<FormState>();
  late final _name = TextEditingController(text: context.read<SessionProvider>().user!.name);
  late final _phone = TextEditingController(text: context.read<SessionProvider>().user!.phone);
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _savingProfile = false;
  bool _savingPw = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _current, _next, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _saveProfile() async {
    if (!_profileForm.currentState!.validate()) return;
    setState(() => _savingProfile = true);
    final uid = context.read<SessionProvider>().user!.uid;
    await runGuarded(
      context,
      () => context.read<UserRepository>().updateOwnProfile(uid, name: _name.text, phone: _phone.text),
      success: 'Profile saved',
    );
    if (mounted) setState(() => _savingProfile = false);
  }

  Future<void> _changePassword() async {
    if (!_pwForm.currentState!.validate()) return;
    setState(() => _savingPw = true);
    final ok = await runGuarded(
      context,
      () => context.read<SessionProvider>().auth.changePassword(_current.text, _next.text),
      success: 'Password changed',
    );
    if (ok) {
      _current.clear();
      _next.clear();
      _confirm.clear();
    }
    if (mounted) setState(() => _savingPw = false);
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final t = Theme.of(context).textTheme;
    return PageScaffold(
      title: 'Profile',
      subtitle: '${user.role.label} · ${user.email}${user.username != null ? ' · @${user.username}' : ''}',
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: _profileForm,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Your details', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 16),
                        FieldRow(children: [
                          TextFormField(
                            controller: _name,
                            decoration: const InputDecoration(labelText: 'Full name'),
                            validator: (v) => Validators.required(v, 'Name'),
                          ),
                          TextFormField(
                            controller: _phone,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(labelText: 'Phone number'),
                            validator: Validators.phone,
                          ),
                        ]),
                        if (user.employeeId != null) ...[
                          const SizedBox(height: 12),
                          Text('Employee ID: ${user.employeeId}'),
                        ],
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            onPressed: _savingProfile ? null : _saveProfile,
                            child: Text(_savingProfile ? 'Saving…' : 'Save'),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: _pwForm,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Change password', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _current,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: 'Current password'),
                          validator: (v) => (v == null || v.isEmpty) ? 'Enter your current password' : null,
                        ),
                        const SizedBox(height: 14),
                        FieldRow(children: [
                          TextFormField(
                            controller: _next,
                            obscureText: true,
                            decoration: const InputDecoration(labelText: 'New password'),
                            validator: Validators.password,
                          ),
                          TextFormField(
                            controller: _confirm,
                            obscureText: true,
                            decoration: const InputDecoration(labelText: 'Confirm new password'),
                            validator: (v) => v != _next.text ? 'Passwords do not match' : null,
                          ),
                        ]),
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            onPressed: _savingPw ? null : _changePassword,
                            child: Text(_savingPw ? 'Updating…' : 'Update password'),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
