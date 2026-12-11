import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show RateType;
import '../../core/money.dart';
import '../../core/validators.dart';
import '../../models/customer.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';

/// Add / edit a shop (admin).
class CustomerForm extends StatefulWidget {
  const CustomerForm({super.key, this.customer});
  final Customer? customer;

  @override
  State<CustomerForm> createState() => _CustomerFormState();
}

class _CustomerFormState extends State<CustomerForm> {
  final _form = GlobalKey<FormState>();
  late final c = widget.customer;
  late final _shop = TextEditingController(text: c?.shopName);
  late final _owner = TextEditingController(text: c?.ownerName);
  late final _phone = TextEditingController(text: c?.phone);
  late final _alt = TextEditingController(text: c?.altPhone);
  late final _address = TextEditingController(text: c?.address);
  late final _place = TextEditingController(text: c?.place);
  late final _opening = TextEditingController(text: c == null ? '' : Money.toInput(c!.openingBalance));
  late final _limit = TextEditingController(text: c?.creditLimit == null ? '' : Money.toInput(c!.creditLimit!));
  late int _terms = c?.paymentTermsDays ?? 0;
  late bool _active = c?.active ?? true;
  late RateType _priceLevel = c?.priceLevel ?? RateType.selling;
  bool _busy = false;

  @override
  void dispose() {
    for (final x in [_shop, _owner, _phone, _alt, _address, _place, _opening, _limit]) {
      x.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final next = Customer(
      id: c?.id ?? '',
      code: c?.code ?? '',
      shopName: _shop.text.trim(),
      ownerName: _owner.text.trim(),
      phone: _phone.text.trim(),
      altPhone: _alt.text.trim(),
      address: _address.text.trim(),
      place: _place.text.trim(),
      openingBalance: _opening.text.trim().isEmpty ? 0 : Money.parse(_opening.text, allowNegative: true)!,
      creditLimit: _limit.text.trim().isEmpty ? null : Money.parse(_limit.text),
      paymentTermsDays: _terms,
      active: _active,
      priceLevel: _priceLevel,
      ledgerNet: c?.ledgerNet ?? 0,
    );
    setState(() => _busy = true);
    final repo = context.read<CustomersProvider>().repo;
    final actor = context.read<SessionProvider>().user!;
    final ok = await runGuarded(
      context,
      () => c == null ? repo.create(actor, next) : repo.update(actor, c!, next),
      success: c == null ? 'Shop added' : 'Shop updated',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final terms = {...paymentTermOptions, _terms}.toList()..sort();
    return DialogFrame(
      title: c == null ? 'Add shop' : 'Edit ${c!.code}',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save shop')),
      ],
      body: Form(
        key: _form,
        child: Column(children: [
          FieldRow(children: [
            TextFormField(
              controller: _shop,
              decoration: const InputDecoration(labelText: 'Shop name *'),
              validator: (v) => Validators.required(v, 'Shop name'),
            ),
            TextFormField(
              controller: _owner,
              decoration: const InputDecoration(labelText: 'Owner name *'),
              validator: (v) => Validators.required(v, 'Owner name'),
            ),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Contact number *'),
              validator: Validators.phone,
            ),
            TextFormField(
              controller: _alt,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Alternative number'),
              validator: (v) => Validators.phone(v, isRequired: false),
            ),
          ]),
          const SizedBox(height: 14),
          TextFormField(
            controller: _address,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Address'),
          ),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _place,
              decoration: const InputDecoration(labelText: 'Place *', helperText: 'Town / area, used for search'),
              validator: (v) => Validators.required(v, 'Place'),
            ),
            DropdownButtonFormField<int>(
              initialValue: _terms,
              decoration: const InputDecoration(labelText: 'Payment terms'),
              items: [for (final d in terms) DropdownMenuItem(value: d, child: Text(paymentTermsLabel(d)))],
              onChanged: (v) => setState(() => _terms = v!),
            ),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _opening,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(
                labelText: 'Opening balance',
                prefixText: '₹ ',
                helperText: 'Amount owed before using this app (negative = advance)',
              ),
              validator: (v) => Validators.money(v, isRequired: false, allowNegative: true),
            ),
            TextFormField(
              controller: _limit,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Credit limit', prefixText: '₹ ', helperText: 'Leave empty for no limit'),
              validator: (v) => Validators.money(v, isRequired: false),
            ),
          ]),
          const SizedBox(height: 14),
          DropdownButtonFormField<RateType>(
            initialValue: _priceLevel,
            decoration: const InputDecoration(
              labelText: 'Price list',
              helperText: 'Rate used when billing this shop',
            ),
            items: const [
              DropdownMenuItem(value: RateType.selling, child: Text('Retail (selling rate)')),
              DropdownMenuItem(value: RateType.wholesale, child: Text('Wholesale rate')),
            ],
            onChanged: (v) => setState(() => _priceLevel = v!),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            subtitle: const Text('Inactive shops cannot be selected for new orders'),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
        ]),
      ),
    );
  }
}
