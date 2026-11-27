String formatRupees(int paise) {
  // Split before taking the absolute value so the minimum signed int also fits.
  final rupees = (paise ~/ 100).abs().toString();
  final fraction = paise.remainder(100).abs().toString().padLeft(2, '0');
  final sign = paise < 0 ? '-' : '';

  if (rupees.length <= 3) {
    return '$sign₹$rupees.$fraction';
  }

  final prefixLength = rupees.length - 3;
  final grouped = StringBuffer();
  for (var index = 0; index < prefixLength; index++) {
    if (index > 0 && (prefixLength - index).isEven) {
      grouped.write(',');
    }
    grouped.write(rupees[index]);
  }
  grouped
    ..write(',')
    ..write(rupees.substring(prefixLength));

  return '$sign₹$grouped.$fraction';
}
