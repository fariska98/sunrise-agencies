import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/validators.dart';
import '../../models/app_user.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';

/// Add a salesman (creates their login) or edit one (admin).
class SalesmanForm extends StatefulWidget {
  const SalesmanForm({super.key, this.user});
  final AppUser? user;

  @override
  State<SalesmanForm> createState() => _SalesmanFormState();
}

class _SalesmanFormState extends State<SalesmanForm> {
  final _form = GlobalKey<FormState>();
  late final u = widget.user;
  late final _name = TextEditingController(text: u?.name);
  late final _email = TextEditingController(text: u?.email);
  late final _username = TextEditingController(text: u?.username);
  late final _phone = TextEditingController(text: u?.phone);
  late final _employeeId = TextEditingController(text: u?.employeeId);
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _email, _username, _phone, _employeeId, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final repo = context.read<UsersProvider>().repo;
    final actor = context.read<SessionProvider>().user!;
    final ok = await runGuarded(
      context,
      () => u == null
          ? repo.createSalesman(
              actor: actor,
              name: _name.text,
              email: _email.text,
              password: _password.text,
              phone: _phone.text,
              username: _username.text,
              employeeId: _employeeId.text,
            )
          : repo.updateUser(
              actor: actor,
              before: u!,
              name: _name.text,
              phone: _phone.text,
              username: _username.text,
              employeeId: _employeeId.text,
            ),
      success: u == null ? 'Salesman account created' : 'Salesman updated',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = u != null;
    return DialogFrame(
      title: editing ? 'Edit salesman' : 'Add salesman',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Saving…' : (editing ? 'Save changes' : 'Create account')),
        ),
      ],
      body: Form(
        key: _form,
        child: Column(children: [
          FieldRow(children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Full name *'),
              validator: (v) => Validators.required(v, 'Name'),
            ),
            TextFormField(
              controller: _employeeId,
              decoration: const InputDecoration(labelText: 'Employee ID'),
            ),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone number *'),
              validator: Validators.phone,
            ),
            TextFormField(
              controller: _username,
              decoration: const InputDecoration(labelText: 'Username', helperText: 'Optional, for signing in'),
              validator: Validators.username,
            ),
          ]),
          const SizedBox(height: 14),
          TextFormField(
            controller: _email,
            enabled: !editing,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: 'Email *',
              helperText: editing ? 'Email can\'t be changed after the account is created' : 'Used to sign in and reset the password',
            ),
            validator: Validators.email,
          ),
          if (!editing) ...[
            const SizedBox(height: 14),
            TextFormField(
              controller: _password,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: 'Initial password *',
                helperText: 'Share it with the salesman; they can change it from Profile',
                suffixIcon: IconButton(
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: Validators.password,
            ),
          ],
        ]),
      ),
    );
  }
}
