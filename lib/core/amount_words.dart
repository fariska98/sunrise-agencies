/// Amount in words using the Indian numbering system (thousand, lakh, crore),
/// as printed on invoices: 125050 paise -> "Rupees One Thousand Two Hundred
/// Fifty and Fifty Paise Only".
String amountInWords(int paise) {
  if (paise < 0) return 'Minus ${amountInWords(-paise)}';
  final rupees = paise ~/ 100;
  final p = paise % 100;
  final r = rupees == 0 ? 'Zero' : _words(rupees);
  final tail = p == 0 ? '' : ' and ${_words(p)} Paise';
  return 'Rupees $r$tail Only';
}

const _ones = [
  '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve',
  'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen',
];
const _tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

String _belowHundred(int n) {
  if (n < 20) return _ones[n];
  final o = n % 10;
  return o == 0 ? _tens[n ~/ 10] : '${_tens[n ~/ 10]} ${_ones[o]}';
}

String _belowThousand(int n) {
  final h = n ~/ 100;
  final rest = n % 100;
  return [if (h > 0) '${_ones[h]} Hundred', if (rest > 0) _belowHundred(rest)].join(' ');
}

String _words(int n) {
  final parts = <String>[];
  final crore = n ~/ 10000000;
  n %= 10000000;
  final lakh = n ~/ 100000;
  n %= 100000;
  final thousand = n ~/ 1000;
  n %= 1000;
  if (crore > 0) parts.add('${_words(crore)} Crore');
  if (lakh > 0) parts.add('${_belowHundred(lakh)} Lakh');
  if (thousand > 0) parts.add('${_belowHundred(thousand)} Thousand');
  if (n > 0) parts.add(_belowThousand(n));
  return parts.join(' ');
}
