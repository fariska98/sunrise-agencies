import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme.dart';

/// The hex-nut sunrise mark. On navy/dark backgrounds the lighter-hex
/// variant is used so the nut outline stays visible.
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.size = 40, this.onDark = false});
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
        onDark || Theme.of(context).brightness == Brightness.dark
            ? 'assets/brand/logo-mark-dark.svg'
            : 'assets/brand/logo-mark.svg',
        width: size,
        height: size,
        semanticsLabel: 'Sunrise Agencies',
      );
}

/// Mark + wordmark. The wordmark is real Flutter text (crisp at any size,
/// no reliance on SVG font rendering).
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 40, this.onDark = false, this.showTagline = false});
  final double size;
  final bool onDark;
  final bool showTagline;

  @override
  Widget build(BuildContext context) {
    final dark = onDark || Theme.of(context).brightness == Brightness.dark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LogoMark(size: size, onDark: dark),
        SizedBox(width: size * 0.28),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SUNRISE',
              style: TextStyle(
                fontSize: size * 0.46,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: dark ? Colors.white : Brand.navy,
              ),
            ),
            Text(
              'AGENCIES',
              style: TextStyle(
                fontSize: size * 0.2,
                height: 1.3,
                fontWeight: FontWeight.w600,
                letterSpacing: size * 0.075,
                color: Brand.orange,
              ),
            ),
            if (showTagline)
              Padding(
                padding: EdgeInsets.only(top: size * 0.06),
                child: Text(
                  'HARDWARE DISTRIBUTION',
                  style: TextStyle(
                    fontSize: size * 0.1,
                    letterSpacing: size * 0.025,
                    fontWeight: FontWeight.w500,
                    color: dark ? const Color(0xFFA9B8C8) : Brand.slate,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
