// 🌐 Shows a PDF INSIDE the app on a laptop (Chrome's own PDF viewer in a frame).
// Phones use flutter_pdfview instead — there this file gives an empty box.
export 'web_pdf_frame_stub.dart' if (dart.library.js_interop) 'web_pdf_frame_web.dart';
