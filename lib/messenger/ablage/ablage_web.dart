// SPDX-License-Identifier: GPL-3.0-or-later
import 'ablage_basis.dart';

/// Browser: nur im Speicher.
Future<Ablage> standardAblage({String unterordner = 'messenger'}) async => SpeicherAblage();
