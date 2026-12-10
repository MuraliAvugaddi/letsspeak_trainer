import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

final Set<String> _registered = <String>{};

/// laptop: an <iframe> with the PDF → Chrome shows it with zoom, pages, search
Widget webPdfFrame(String url) {
  final viewType = 'pdf-frame-${url.hashCode}';
  if (_registered.add(viewType)) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) {
      final frame = web.HTMLIFrameElement();
      frame.src = url;
      frame.style.border = 'none';
      frame.style.width = '100%';
      frame.style.height = '100%';
      return frame;
    });
  }
  return HtmlElementView(viewType: viewType);
}
