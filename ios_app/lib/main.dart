import 'package:trackx/main.dart' as shared;

import 'ios_firebase.dart';
import 'store_updates.dart';

void main() => shared.startTrackX(
  packageHost: true,
  initializeCloud: initializeIosFirebase,
  storeUpdates: const IosStoreUpdates(),
);
