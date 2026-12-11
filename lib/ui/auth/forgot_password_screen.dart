import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../providers/session_provider.dart';
import '../widgets/common.dart';
import 'auth_layout.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _id = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<SessionProvider>().auth.sendPasswordReset(_id.text);
      if (mounted) setState(() => _sent = true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthLayout(
      title: 'Reset your password',
      subtitle: 'We\'ll email you a link to choose a new password.',
      child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_sent)
            const FormErrorBanner(
              'If an account exists for that email or username, a reset link is on its way. Check the inbox (and spam folder).',
              info: true,
            ),
          if (_error != null) FormErrorBanner(_error!),
          TextFormField(
            controller: _id,
            onFieldSubmitted: (_) => _submit(),
            decoration: const InputDecoration(labelText: 'Email or username', prefixIcon: Icon(Icons.person_outline)),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter your email or username' : null,
          ),
          const SizedBox(height: 20),
          BusyButton(busy: _busy, label: _sent ? 'Send again' : 'Send reset link', onPressed: _submit),
          const SizedBox(height: 8),
          TextButton(onPressed: () => context.go('/login'), child: const Text('Back to sign in')),
        ]),
      ),
    );
  }
}
