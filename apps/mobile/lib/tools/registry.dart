import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../ui/theme.dart';
import '../ui/tool_page.dart';
import 'custom_pages.dart';
import 'doc_image_tools.dart';
import 'edit_pdf.dart';
import 'image_more.dart';
import 'pdf_more.dart';
import 'pdf_tools.dart';

ToolJob _none() => throw UnimplementedError();

/// Every tool OffDoc has. What a platform can't run is left out of [tools] (see Host.hiddenTools).
final List<ToolDef> allTools = [
  // Organize
  ToolDef(id: 'merge', family: 'PDF', title: 'Merge PDFs', blurb: 'Join several PDFs into one, in the order you choose.', icon: LucideIcons500.fileStack, color: Brand.pdf, accept: Accept.pdf, multi: true, minFiles: 2, create: MergeJob.new, keywords: 'combine join'),
  ToolDef(id: 'compress', family: 'PDF', title: 'Compress PDF', blurb: 'Make a PDF smaller for email and uploads.', icon: LucideIcons500.minimize2, color: Brand.pdf, accept: Accept.pdf, multi: true, create: CompressPdfJob.new, keywords: 'reduce size shrink small'),
  ToolDef(id: 'split', family: 'PDF', title: 'Split PDF', blurb: 'Cut a PDF into parts, or pull out the pages you need.', icon: LucideIcons500.scissors, color: Brand.pdf, accept: Accept.pdf, create: SplitJob.new, keywords: 'extract pages separate'),
  ToolDef(id: 'organize', family: 'PDF', title: 'Organize pages', blurb: 'Reorder, turn and delete pages.', icon: LucideIcons500.layoutList, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'rotate delete reorder move'),
  ToolDef(id: 'rotate', family: 'PDF', title: 'Rotate PDF', blurb: 'Turn pages the right way up, one by one or all together.', icon: LucideIcons500.rotateCw, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'turn sideways'),
  ToolDef(id: 'delete', family: 'PDF', title: 'Delete pages', blurb: 'Remove pages you don\'t need.', icon: LucideIcons500.trash2, color: Brand.pdf, accept: Accept.pdf, create: DeletePagesJob.new, keywords: 'remove pages'),
  ToolDef(id: 'crop', family: 'PDF', title: 'Crop PDF', blurb: 'Drag the edges to trim pages, all the same or one by one.', icon: LucideIcons500.crop, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'margins trim'),
  ToolDef(id: 'compare', family: 'PDF', title: 'Compare PDFs', blurb: 'See what changed between two versions.', icon: LucideIcons500.gitCompare, color: Brand.pdf, accept: Accept.pdf, multi: true, minFiles: 2, maxFiles: 2, create: ComparePdfJob.new, keywords: 'diff changes versions'),
  ToolDef(id: 'repair', family: 'PDF', title: 'Repair PDF', blurb: 'Fix a PDF that won\'t open.', icon: LucideIcons500.wrench, color: Brand.pdf, accept: Accept.pdf, create: RepairJob.new, keywords: 'broken damaged corrupt fix'),
  // Edit & secure
  ToolDef(id: 'editpdf', family: 'Edit & sign', title: 'Edit PDF', blurb: 'Type, highlight, white-out, draw and add pictures.', icon: LucideIcons500.pencilLine, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'annotate write text highlight draw'),
  ToolDef(id: 'sign', family: 'Edit & sign', title: 'Sign PDF', blurb: 'Draw your signature and place it on the page.', icon: LucideIcons500.signature, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'signature'),
  ToolDef(id: 'fillform', family: 'Edit & sign', title: 'Fill form', blurb: 'Fill in a PDF form\'s fields.', icon: LucideIcons500.listChecks, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'form fields application'),
  ToolDef(id: 'watermark', family: 'Edit & sign', title: 'Watermark', blurb: 'Stamp text like CONFIDENTIAL across every page.', icon: LucideIcons500.droplet, color: Brand.pdf, accept: Accept.pdf, create: WatermarkJob.new, keywords: 'stamp draft'),
  ToolDef(id: 'pagenums', family: 'Edit & sign', title: 'Page numbers', blurb: 'Number the pages of a PDF.', icon: LucideIcons500.listOrdered, color: Brand.pdf, accept: Accept.pdf, create: PageNumbersJob.new, keywords: 'numbering footer'),
  ToolDef(id: 'redact', family: 'Edit & sign', title: 'Redact PDF', blurb: 'Black out names, numbers or areas for good.', icon: LucideIcons500.eyeOff, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'hide remove black out privacy censor'),
  ToolDef(id: 'flatten', family: 'Edit & sign', title: 'Flatten PDF', blurb: 'Lock form answers and notes into the page.', icon: LucideIcons500.layers, color: Brand.pdf, accept: Accept.pdf, create: FlattenJob.new, keywords: 'forms annotations lock'),
  ToolDef(id: 'unlock', family: 'Edit & sign', title: 'Remove password', blurb: 'Save a copy that opens without its password. You need to know the password.', icon: LucideIcons500.lockOpen, color: Brand.pdf, accept: Accept.pdf, multi: true, create: UnlockJob.new, keywords: 'unlock decrypt'),
  ToolDef(id: 'protect', family: 'Edit & sign', title: 'Add password', blurb: 'Lock a PDF so it needs a password to open.', icon: LucideIcons500.lock, color: Brand.pdf, accept: Accept.pdf, multi: true, create: ProtectJob.new, keywords: 'encrypt secure lock'),
  ToolDef(id: 'metadata', family: 'Edit & sign', title: 'PDF details', blurb: 'See, change or remove title, author and dates.', icon: LucideIcons500.info, color: Brand.pdf, accept: Accept.pdf, create: _none, keywords: 'metadata properties author privacy'),
  // Convert
  ToolDef(id: 'word2pdf', family: 'Convert', title: 'Word to PDF', blurb: 'Turn .docx files into PDFs.', icon: LucideIcons500.fileText, color: Brand.word, accept: Accept.word, multi: true, create: WordToPdfJob.new, keywords: 'docx convert'),
  ToolDef(id: 'pdf2word', family: 'Convert', title: 'PDF to Word', blurb: 'Get the text of a PDF as an editable Word file.', icon: LucideIcons500.fileType, color: Brand.word, accept: Accept.pdf, create: PdfToWordJob.new, keywords: 'docx convert edit'),
  ToolDef(id: 'excel2pdf', family: 'Convert', title: 'Excel to PDF', blurb: 'Spreadsheets (.xlsx, .csv) as tidy PDF tables.', icon: LucideIcons500.sheet, color: Color(0xFF107C41), accept: Accept.sheet, multi: true, create: SheetToPdfJob.new, keywords: 'xlsx csv spreadsheet'),
  ToolDef(id: 'pdf2excel', family: 'Convert', title: 'PDF to Excel', blurb: 'Tables in a PDF to an .xlsx file.', icon: LucideIcons500.table, color: Color(0xFF107C41), accept: Accept.pdf, create: PdfToSheetJob.new, keywords: 'xlsx spreadsheet table'),
  ToolDef(id: 'ppt2pdf', family: 'Convert', title: 'PowerPoint to PDF', blurb: 'Slides (.pptx) to a PDF.', icon: LucideIcons500.presentation, color: Color(0xFFC43E1C), accept: Accept.slides, multi: true, create: SlidesToPdfJob.new, keywords: 'pptx slides presentation'),
  ToolDef(id: 'pdf2ppt', family: 'Convert', title: 'PDF to PowerPoint', blurb: 'Each page as a slide in a .pptx.', icon: LucideIcons500.monitorPlay, color: Color(0xFFC43E1C), accept: Accept.pdf, create: PdfToSlidesJob.new, keywords: 'pptx slides presentation'),
  ToolDef(id: 'pdf2img', family: 'Convert', title: 'PDF to images', blurb: 'Every page as a JPG or PNG.', icon: LucideIcons500.images, color: Brand.pdf, accept: Accept.pdf, create: PdfToImagesJob.new, keywords: 'jpg png convert'),
  ToolDef(id: 'img2pdf', family: 'Convert', title: 'Images to PDF', blurb: 'Turn photos and screenshots into one PDF.', icon: LucideIcons500.fileImage, color: Brand.pdf, accept: Accept.image, multi: true, create: ImagesToPdfJob.new, keywords: 'photo jpg convert'),
  ToolDef(id: 'extractimg', family: 'Convert', title: 'Pictures from PDF', blurb: 'Save the photos inside a PDF at full quality.', icon: LucideIcons500.imageDown, color: Brand.pdf, accept: Accept.pdf, create: ExtractImagesJob.new, keywords: 'extract images photos'),
  ToolDef(id: 'pdf2text', family: 'Convert', title: 'PDF to text', blurb: 'Copy all the text out of a PDF.', icon: LucideIcons500.textSelect, color: Brand.pdf, accept: Accept.pdf, create: PdfToTextJob.new, keywords: 'copy extract'),
  ToolDef(id: 'word2text', family: 'Convert', title: 'Word to text', blurb: 'Copy the text out of a Word file.', icon: LucideIcons500.textCursorInput, color: Brand.word, accept: Accept.word, create: WordToTextJob.new, keywords: 'docx copy extract'),
  ToolDef(id: 'text2word', family: 'Convert', title: 'Text to Word', blurb: 'Make a Word file from a .txt file.', icon: LucideIcons500.fileType, color: Brand.word, accept: Accept.text, multi: true, create: () => TextToDocJob('docx'), keywords: 'txt docx'),
  ToolDef(id: 'text2pdf', family: 'Convert', title: 'Text to PDF', blurb: 'Make a clean PDF from a .txt file.', icon: LucideIcons500.fileText, color: Brand.word, accept: Accept.text, multi: true, create: () => TextToDocJob('pdf'), keywords: 'txt'),
  // Images
  ToolDef(id: 'imgcompress', family: 'Images', title: 'Compress images', blurb: 'Smaller photos, or under an exact size like 200 KB.', icon: LucideIcons500.imageMinus, color: Brand.image, accept: Accept.image, multi: true, create: ImageCompressJob.new, keywords: 'reduce kb size shrink'),
  ToolDef(id: 'formphoto', family: 'Images', title: 'Form photo maker', blurb: 'Exact size, DPI and KB for passport, visa and exam forms.', icon: LucideIcons500.idCard, color: Brand.image, accept: Accept.image, create: FormPhotoJob.new, keywords: 'passport visa exam ssc upsc kb dpi mm size'),
  ToolDef(id: 'signature', family: 'Images', title: 'Signature cleaner', blurb: 'Turn a photo of your signature into clean ink on a see-through background.', icon: LucideIcons500.penLine, color: Brand.image, accept: Accept.image, create: SignatureJob.new, keywords: 'sign transparent png form'),
  ToolDef(id: 'resize', family: 'Images', title: 'Resize images', blurb: 'Change the pixel size of photos.', icon: LucideIcons500.scaling, color: Brand.image, accept: Accept.image, multi: true, create: ResizeJob.new, keywords: 'dimensions scale'),
  ToolDef(id: 'convert', family: 'Images', title: 'Convert images', blurb: 'HEIC to JPG, PNG to JPG and more.', icon: LucideIcons500.repeat2, color: Brand.image, accept: Accept.image, multi: true, create: ConvertJob.new, keywords: 'heic jpg png webp format'),
  ToolDef(id: 'cropimg', family: 'Images', title: 'Crop & rotate', blurb: 'Trim and straighten a photo.', icon: LucideIcons500.crop, color: Brand.image, accept: Accept.image, create: CropJob.new, keywords: 'cut'),
  ToolDef(id: 'removebg', family: 'Images', title: 'Remove background', blurb: 'Cut out people, pets and things.', icon: LucideIcons500.scissorsLineDashed, color: Brand.image, accept: Accept.image, multi: true, create: RemoveBackgroundJob.new, keywords: 'cutout transparent background'),
  ToolDef(id: 'exif', family: 'Images', title: 'Remove location', blurb: 'Strip location and camera details before you share.', icon: LucideIcons500.mapPinOff, color: Brand.image, accept: Accept.image, multi: true, create: StripMetadataJob.new, keywords: 'exif metadata privacy gps'),
  // Photo edit
  ToolDef(id: 'adjust', family: 'Photo edit', title: 'Adjust & filters', blurb: 'Brightness, contrast, colour, black & white, flip.', icon: LucideIcons500.slidersHorizontal, color: Color(0xFF0E9384), accept: Accept.image, create: _none, keywords: 'brightness contrast filter flip mirror black white'),
  ToolDef(id: 'hide', family: 'Photo edit', title: 'Blur & hide', blurb: 'Blur, pixelate or black out faces and details.', icon: LucideIcons500.blend, color: Color(0xFF0E9384), accept: Accept.image, create: _none, keywords: 'blur pixelate censor face number plate privacy'),
  ToolDef(id: 'textimg', family: 'Photo edit', title: 'Add text', blurb: 'Write on photos, or watermark them all over.', icon: LucideIcons500.type, color: Color(0xFF0E9384), accept: Accept.image, multi: true, create: TextOnImageJob.new, keywords: 'watermark caption copyright'),
  ToolDef(id: 'frame', family: 'Photo edit', title: 'Border & corners', blurb: 'Add a border or round the corners.', icon: LucideIcons500.square, color: Color(0xFF0E9384), accept: Accept.image, multi: true, create: FrameJob.new, keywords: 'border frame rounded padding'),
  ToolDef(id: 'join', family: 'Photo edit', title: 'Join images', blurb: 'Stack pictures top to bottom or side by side.', icon: LucideIcons500.rows3, color: Color(0xFF0E9384), accept: Accept.image, multi: true, minFiles: 2, create: JoinJob.new, keywords: 'stitch combine long screenshot merge'),
  ToolDef(id: 'collage', family: 'Photo edit', title: 'Collage', blurb: 'Put photos together in a grid.', icon: LucideIcons500.layoutGrid, color: Color(0xFF0E9384), accept: Accept.image, multi: true, minFiles: 2, create: CollageJob.new, keywords: 'grid combine'),
  ToolDef(id: 'splitimg', family: 'Photo edit', title: 'Split image', blurb: 'Cut a photo into a grid of pieces.', icon: LucideIcons500.grid3x3, color: Color(0xFF0E9384), accept: Accept.image, create: SplitImageJob.new, keywords: 'instagram grid panorama pieces'),
  ToolDef(id: 'gif', family: 'Photo edit', title: 'Make GIF', blurb: 'Animate photos into a GIF.', icon: LucideIcons500.film, color: Color(0xFF0E9384), accept: Accept.image, multi: true, minFiles: 2, create: GifJob.new, keywords: 'animation'),
  ToolDef(id: 'details', family: 'Photo edit', title: 'Photo details', blurb: 'When, where and with what a photo was taken.', icon: LucideIcons500.info, color: Color(0xFF0E9384), accept: Accept.image, create: PhotoDetailsJob.new, keywords: 'exif metadata camera date location'),
  ToolDef(id: 'palette', family: 'Photo edit', title: 'Colour palette', blurb: 'The main colours of a picture, with codes.', icon: LucideIcons500.palette, color: Color(0xFF0E9384), accept: Accept.image, create: PaletteJob.new, keywords: 'colors hex picker'),
  // Scan & codes
  ToolDef(id: 'scan', family: 'Scan & text', title: 'Scan to PDF', blurb: 'Use the camera to scan paper into a PDF.', icon: LucideIcons500.scanLine, color: Brand.scan, accept: Accept.none, create: _none, keywords: 'camera paper document'),
  ToolDef(id: 'ocrpdf', family: 'Scan & text', title: 'Searchable PDF', blurb: 'Make a scanned PDF searchable and copyable.', icon: LucideIcons500.fileSearch, color: Brand.scan, accept: Accept.pdf, create: OcrPdfJob.new, keywords: 'ocr scan text search'),
  ToolDef(id: 'ocr', family: 'Scan & text', title: 'Image to text', blurb: 'Read the text in photos and screenshots.', icon: LucideIcons500.scanText, color: Brand.scan, accept: Accept.image, multi: true, create: OcrJob.new, keywords: 'ocr recognise copy hindi'),
  ToolDef(id: 'qrmake', family: 'Scan & text', title: 'QR code maker', blurb: 'QR codes for links, Wi-Fi, phone or UPI.', icon: LucideIcons500.qrCode, color: Brand.scan, accept: Accept.none, create: _none, keywords: 'qr generate wifi upi'),
  ToolDef(id: 'qrread', family: 'Scan & text', title: 'Read QR code', blurb: 'Read QR codes and barcodes in a photo or screenshot.', icon: LucideIcons500.scanQrCode, color: Brand.scan, accept: Accept.image, create: ScanQrJob.new, keywords: 'qr barcode scan decode'),
];

/// The tools this device can run: the only list the UI shows.
final List<ToolDef> tools = [for (final t in allTools) if (Host.available(t.id)) t];

const families = ['PDF', 'Edit & sign', 'Convert', 'Images', 'Photo edit', 'Scan & text'];

ToolDef toolById(String id) => tools.firstWhere((t) => t.id == id);

/// The tool, if this device can run it.
ToolDef? maybeTool(String id) => Host.available(id) ? toolById(id) : null;

/// Opens a tool, with files already chosen if there are some.
Future<void> openTool(BuildContext context, ToolDef tool, [List<String> files = const []]) {
  final Widget page = switch (tool.id) {
    'organize' => OrganizePage(tool: tool, initial: files),
    'sign' => SignPage(tool: tool, initial: files),
    'scan' => ScanPage(tool: tool),
    'redact' => RedactPage(tool: tool, initial: files),
    'rotate' => RotatePage(tool: tool, initial: files),
    'crop' => CropPage(tool: tool, initial: files),
    'fillform' => FillFormPage(tool: tool, initial: files),
    'metadata' => MetadataPage(tool: tool, initial: files),
    'editpdf' => EditPdfPage(tool: tool, initial: files),
    'adjust' => AdjustPage(tool: tool, initial: files),
    'hide' => HidePartsPage(tool: tool, initial: files),
    'qrmake' => QrMakerPage(tool: tool),
    _ => FileToolPage(tool: tool, initial: files),
  };
  return Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// The tools that can take all of these files.
List<ToolDef> toolsFor(List<String> files) =>
    tools.where((t) => t.accept != Accept.none && files.every((f) => accepts(t.accept, f)) && (t.multi || files.length == 1)).toList();
