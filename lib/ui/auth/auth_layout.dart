import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../widgets/brand_logo.dart';

/// Split layout for sign-in screens: brand panel on desktop, logo on top on phones.
class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.title, required this.subtitle, required this.child});
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final form = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!wide) ...[const Center(child: BrandLogo(size: 52, showTagline: true)), const SizedBox(height: 36)],
            Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(subtitle, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 28),
            child,
          ]),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: wide
          ? Row(children: [
              const Expanded(flex: 5, child: _BrandPanel()),
              Expanded(flex: 6, child: form),
            ])
          : SafeArea(child: form),
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Brand.navy, Color(0xFF173A5E)],
          ),
        ),
        padding: const EdgeInsets.all(56),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const BrandLogo(size: 56, onDark: true, showTagline: true),
          const Spacer(),
          Text(
            'Sales & Billing,\nsimplified.',
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Products, shops, orders, invoices and payments for the whole sales team — in one place.',
            style: TextStyle(color: Colors.white70, fontSize: 16, height: 1.5),
          ),
          const Spacer(),
          Text('© ${DateTime.now().year} Sunrise Agencies',
              style: const TextStyle(color: Colors.white38, fontSize: 12)),
        ]),
      );
}

/// Inline error banner for forms.
class FormErrorBanner extends StatelessWidget {
  const FormErrorBanner(this.message, {super.key, this.info = false});
  final String message;
  final bool info;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = info ? cs.primary : cs.error;
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(info ? Icons.info_outline : Icons.error_outline, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(message, style: TextStyle(color: color))),
      ]),
    );
  }
}

/// Small helper so screens can share the "busy" button pattern.
class BusyButton extends StatelessWidget {
  const BusyButton({super.key, required this.busy, required this.label, required this.onPressed});
  final bool busy;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
            : Text(label),
      );
}

