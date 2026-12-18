// Whether this run is the desktop app (docs/design/desktop.md): one Flutter app, the
// screens change on a computer.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// Tests run on a computer too: they say which layout they mean.
@visibleForTesting
bool? debugDesktop;

/// The window's own title bar (desktop/ui/desktop_title_bar.dart): what a dialog leaves free.
const desktopTitleBar = 40.0;

bool get isDesktop => debugDesktop ?? (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
