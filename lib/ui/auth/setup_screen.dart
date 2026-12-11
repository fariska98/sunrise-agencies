import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/validators.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';
import 'auth_layout.dart';

/// One-time creation of the first admin. Firestore rules only permit this
/// while no admin has been set up (`settings/bootstrap` absent).
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool? _available;
  String? _error;

  @override
  void initState() {
    super.initState();
    context.read<SessionProvider>().auth.needsFirstAdmin().then((v) {
      if (mounted) setState(() => _available = v);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<SessionProvider>().createFirstAdmin(
            name: _name.text,
            email: _email.text,
            password: _password.text,
            phone: _phone.text,
          );
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_available == false) {
      return AuthLayout(
        title: 'Setup complete',
        subtitle: 'The admin account has already been created.',
        child: FilledButton(onPressed: () => context.go('/login'), child: const Text('Go to sign in')),
      );
    }
    return AuthLayout(
      title: 'Set up Sunrise Agencies',
      subtitle: 'Create the administrator account. This can only be done once.',
      child: _available == null
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _form,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_error != null) FormErrorBanner(_error!),
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Full name'),
                  validator: (v) => Validators.required(v, 'Name'),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email'),
                  validator: Validators.email,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone number'),
                  validator: Validators.phone,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password', helperText: 'At least 8 characters'),
                  validator: Validators.password,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _confirm,
                  obscureText: true,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(labelText: 'Confirm password'),
                  validator: (v) => v != _password.text ? 'Passwords do not match' : null,
                ),
                const SizedBox(height: 22),
                BusyButton(busy: _busy, label: 'Create admin account', onPressed: _submit),
                const SizedBox(height: 8),
                TextButton(onPressed: () => context.go('/login'), child: const Text('Back to sign in')),
              ]),
            ),
    );
  }
}
