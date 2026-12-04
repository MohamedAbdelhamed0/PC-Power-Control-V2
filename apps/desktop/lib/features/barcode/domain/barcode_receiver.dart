enum BarcodeSuffix {
  none('None'),
  enter('Enter'),
  tab('Tab');

  const BarcodeSuffix(this.label);

  final String label;
}

class BarcodeReceiver {
  const BarcodeReceiver({required this.clientId, required this.suffix});

  final String clientId;
  final BarcodeSuffix suffix;
}
