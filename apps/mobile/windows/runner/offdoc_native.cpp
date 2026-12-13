// OffDoc's Windows engine. See offdoc_native.h.
//
// Method names, arguments, results and error codes match ios/Runner/OffDocNative.swift, so the Dart
// side (lib/core/native.dart) is the same on every platform. A few Windows jobs run in Dart instead
// (text, page images, rich text to PDF: lib/core/windows_engine.dart). Methods this engine doesn't
// have answer "unsupported", and the tools that need them are hidden on Windows (lib/core/platform.dart).

#include "offdoc_native.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <propvarutil.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <qpdf/Buffer.hh>
#include <qpdf/Constants.h>
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFExc.hh>
#include <qpdf/QPDFObjectHandle.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <qpdf/QPDFWriter.hh>

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <deque>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <sstream>
#include <thread>
#include <atomic>
#include <tuple>
#include <variant>

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace offdoc {
namespace {

// ---------- Plumbing ----------

struct JobError {
  std::string code;
  std::string message;
};

HWND g_window = nullptr;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_desktop;
std::mutex g_lock;
std::deque<std::function<void()>> g_replies;
std::vector<std::string> g_pending;
std::atomic<int> g_running{0};
bool g_pendingView = true;

void Post(std::function<void()> fn) {
  {
    std::lock_guard<std::mutex> l(g_lock);
    g_replies.push_back(std::move(fn));
  }
  if (g_window) ::PostMessage(g_window, kResultMessage, 0, 0);
}

std::wstring Wide(const std::string& s) {
  if (s.empty()) return L"";
  int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring w(n, 0);
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
  return w;
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return "";
  int n = ::WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  ::WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), s.data(), n, nullptr, nullptr);
  return s;
}

const EncodableValue* Get(const EncodableMap& m, const char* key) {
  auto it = m.find(EncodableValue(std::string(key)));
  if (it == m.end() || it->second.IsNull()) return nullptr;
  return &it->second;
}

std::string Str(const EncodableMap& m, const char* key, const std::string& def = "") {
  auto v = Get(m, key);
  if (v && std::holds_alternative<std::string>(*v)) return std::get<std::string>(*v);
  return def;
}

int64_t Int(const EncodableMap& m, const char* key, int64_t def = 0) {
  auto v = Get(m, key);
  if (!v) return def;
  if (std::holds_alternative<int32_t>(*v)) return std::get<int32_t>(*v);
  if (std::holds_alternative<int64_t>(*v)) return std::get<int64_t>(*v);
  if (std::holds_alternative<double>(*v)) return (int64_t)std::get<double>(*v);
  return def;
}

double Dbl(const EncodableMap& m, const char* key, double def = 0) {
  auto v = Get(m, key);
  if (!v) return def;
  if (std::holds_alternative<double>(*v)) return std::get<double>(*v);
  if (std::holds_alternative<int32_t>(*v)) return std::get<int32_t>(*v);
  if (std::holds_alternative<int64_t>(*v)) return (double)std::get<int64_t>(*v);
  return def;
}

bool Bool(const EncodableMap& m, const char* key, bool def = false) {
  auto v = Get(m, key);
  if (v && std::holds_alternative<bool>(*v)) return std::get<bool>(*v);
  return def;
}

bool Has(const EncodableMap& m, const char* key) { return Get(m, key) != nullptr; }

EncodableList List(const EncodableMap& m, const char* key) {
  auto v = Get(m, key);
  if (v && std::holds_alternative<EncodableList>(*v)) return std::get<EncodableList>(*v);
  return {};
}

EncodableMap Map(const EncodableValue& v) {
  if (std::holds_alternative<EncodableMap>(v)) return std::get<EncodableMap>(v);
  return {};
}

int64_t AsInt(const EncodableValue& v, int64_t def = 0) {
  if (std::holds_alternative<int32_t>(v)) return std::get<int32_t>(v);
  if (std::holds_alternative<int64_t>(v)) return std::get<int64_t>(v);
  if (std::holds_alternative<double>(v)) return (int64_t)std::get<double>(v);
  return def;
}

std::optional<std::vector<int>> IntList(const EncodableMap& m, const char* key) {
  auto v = Get(m, key);
  if (!v || !std::holds_alternative<EncodableList>(*v)) return std::nullopt;
  std::vector<int> out;
  for (auto& x : std::get<EncodableList>(*v)) out.push_back((int)AsInt(x));
  return out;
}

EncodableValue V(const std::string& s) { return EncodableValue(s); }
EncodableValue V(const char* s) { return EncodableValue(std::string(s)); }

int64_t FileSize(const std::string& path) {
  WIN32_FILE_ATTRIBUTE_DATA d;
  if (!::GetFileAttributesExW(Wide(path).c_str(), GetFileExInfoStandard, &d)) return 0;
  return ((int64_t)d.nFileSizeHigh << 32) | d.nFileSizeLow;
}

std::string Join(const std::string& dir, const std::string& name) {
  if (dir.empty()) return name;
  char last = dir.back();
  return (last == '\\' || last == '/') ? dir + name : dir + "\\" + name;
}

void Remove(const std::string& path) { ::DeleteFileW(Wide(path).c_str()); }

void Check(HRESULT hr, const char* what) {
  if (FAILED(hr)) {
    std::ostringstream s;
    s << what << " (0x" << std::hex << (unsigned)hr << ")";
    throw JobError{"failed", s.str()};
  }
}

// ---------- PDF (qpdf) ----------

std::unique_ptr<QPDF> OpenPdf(const std::string& path, const std::string& password) {
  auto q = std::make_unique<QPDF>();
  q->setSuppressWarnings(true);
  try {
    q->processFile(path.c_str(), password.empty() ? nullptr : password.c_str());
  } catch (QPDFExc& e) {
    if (e.getErrorCode() == qpdf_e_password) {
      if (password.empty()) throw JobError{"password", "This PDF needs its password."};
      throw JobError{"wrongPassword", "That password didn't open the PDF."};
    }
    throw JobError{"unreadable", "This file isn't a PDF OffDoc can read."};
  } catch (std::exception&) {
    throw JobError{"unreadable", "This file isn't a PDF OffDoc can read."};
  }
  return q;
}

void WritePdf(QPDF& q, const std::string& out, std::function<void(QPDFWriter&)> configure = nullptr) {
  Remove(out);
  try {
    QPDFWriter w(q, out.c_str());
    w.setPreserveEncryption(false);
    w.setStreamDataMode(qpdf_s_compress);
    w.setObjectStreamMode(qpdf_o_generate);
    if (configure) configure(w);
    w.write();
  } catch (JobError&) {
    throw;
  } catch (std::exception& e) {
    throw JobError{"writeFailed", std::string("Couldn't save the new PDF. ") + e.what()};
  }
}

std::vector<QPDFPageObjectHelper> Pages(QPDF& q) { return QPDFPageDocumentHelper(q).getAllPages(); }

int Rotation(QPDFPageObjectHelper& page) {
  auto r = page.getAttribute("/Rotate", false);
  int deg = r.isInteger() ? r.getIntValueAsInt() : 0;
  return ((deg % 360) + 360) % 360;
}

// A new, empty document holding copies of the given pages of |src| (with extra rotation).
std::unique_ptr<QPDF> CopyPages(QPDF& src, const std::vector<int>& indexes, const std::vector<int>* rotations = nullptr) {
  auto out = std::make_unique<QPDF>();
  out->emptyPDF();
  auto pages = Pages(src);
  QPDFPageDocumentHelper dest(*out);
  std::set<int> used;
  for (size_t n = 0; n < indexes.size(); n++) {
    int i = indexes[n];
    if (i < 0 || i >= (int)pages.size()) continue;
    QPDFObjectHandle page = pages[i].getObjectHandle();
    if (!used.insert(i).second) {
      // The same page twice: a second, independent copy.
      page = out->makeIndirectObject(out->copyForeignObject(page).shallowCopy());
    }
    dest.addPage(QPDFPageObjectHelper(page), false);
    if (rotations && n < rotations->size()) {
      // Absolute, from the source page: a repeated page must not inherit the first copy's turn.
      auto added = Pages(*out);
      added.back().rotatePage((((Rotation(pages[i]) + (*rotations)[n]) % 360) + 360) % 360, false);
    }
  }
  return out;
}

std::vector<int> AllPages(QPDF& q) {
  std::vector<int> v(Pages(q).size());
  for (size_t i = 0; i < v.size(); i++) v[i] = (int)i;
  return v;
}

QPDFObjectHandle::Rectangle Box(QPDFPageObjectHelper& page) {
  return page.getCropBox(false, false).getArrayAsRectangle();
}

EncodableValue Info(const EncodableMap& a) {
  std::string path = Str(a, "path"), pw = Str(a, "password");
  QPDF q;
  q.setSuppressWarnings(true);
  bool locked = false;
  int pages = 0;
  try {
    q.processFile(path.c_str(), pw.empty() ? nullptr : pw.c_str());
    pages = (int)Pages(q).size();
  } catch (QPDFExc& e) {
    if (e.getErrorCode() != qpdf_e_password) throw JobError{"unreadable", "This file isn't a PDF OffDoc can read."};
    locked = true;
  } catch (std::exception&) {
    throw JobError{"unreadable", "This file isn't a PDF OffDoc can read."};
  }
  bool encrypted = locked;
  if (!locked) {
    try {
      encrypted = q.isEncrypted();
    } catch (...) {
    }
  }
  return EncodableValue(EncodableMap{{V("pages"), EncodableValue(pages)}, {V("encrypted"), EncodableValue(encrypted)}, {V("locked"), EncodableValue(locked)}});
}

EncodableValue Merge(const EncodableMap& a) {
  auto paths = List(a, "paths");
  auto pwMap = Get(a, "passwords") ? Map(*Get(a, "passwords")) : EncodableMap{};
  QPDF out;
  out.emptyPDF();
  QPDFPageDocumentHelper dest(out);
  std::vector<std::unique_ptr<QPDF>> sources;  // must outlive the write
  for (auto& pv : paths) {
    if (!std::holds_alternative<std::string>(pv)) throw JobError{"failed", "A file path is missing."};
    std::string p = std::get<std::string>(pv);
    auto src = OpenPdf(p, Str(pwMap, p.c_str()));
    for (auto& page : Pages(*src)) dest.addPage(page, false);
    sources.push_back(std::move(src));
  }
  std::string o = Str(a, "out");
  WritePdf(out, o);
  return V(o);
}

EncodableValue Organize(const EncodableMap& a) {
  auto src = OpenPdf(Str(a, "path"), Str(a, "password"));
  std::vector<int> idx, rot;
  for (auto& pv : List(a, "pages")) {
    auto m = Map(pv);
    idx.push_back((int)Int(m, "i"));
    rot.push_back((int)Int(m, "r"));
  }
  auto out = CopyPages(*src, idx, &rot);
  if (Pages(*out).empty()) throw JobError{"empty", "Keep at least one page."};
  std::string o = Str(a, "out");
  WritePdf(*out, o);
  return V(o);
}

EncodableValue Split(const EncodableMap& a) {
  auto src = OpenPdf(Str(a, "path"), Str(a, "password"));
  int count = (int)Pages(*src).size();
  auto ranges = List(a, "ranges");
  std::string dir = Str(a, "outDir"), base = Str(a, "base");
  EncodableList outs;
  for (size_t n = 0; n < ranges.size(); n++) {
    if (!std::holds_alternative<EncodableList>(ranges[n])) continue;
    auto r = std::get<EncodableList>(ranges[n]);
    if (r.size() < 2) continue;
    int lo = std::max(0, (int)AsInt(r[0])), hi = std::min(count - 1, (int)AsInt(r[1]));
    if (lo > hi) continue;
    std::vector<int> idx;
    for (int i = lo; i <= hi; i++) idx.push_back(i);
    auto part = CopyPages(*src, idx);
    std::string name = ranges.size() == 1 ? base + ".pdf" : base + " part " + std::to_string(n + 1) + ".pdf";
    std::string o = Join(dir, name);
    WritePdf(*part, o);
    outs.push_back(V(o));
  }
  return EncodableValue(outs);
}

EncodableValue Unlock(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  std::string o = Str(a, "out");
  WritePdf(*q, o);
  return V(o);
}

EncodableValue Protect(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "current"));
  std::string pw = Str(a, "password"), o = Str(a, "out");
  WritePdf(*q, o, [&](QPDFWriter& w) {
    // AES-256, like PDFKit and PdfBox: everything allowed once opened.
    w.setR6EncryptionParameters(pw.c_str(), pw.c_str(), true, true, true, true, true, true, qpdf_r3p_full, true);
  });
  return V(o);
}

EncodableValue Repair(const EncodableMap& a) {
  std::unique_ptr<QPDF> q;
  try {
    q = OpenPdf(Str(a, "path"), Str(a, "password"));
  } catch (JobError& e) {
    if (e.code == "unreadable") throw JobError{"unreadable", "This PDF is too damaged to open."};
    throw;
  }
  std::string o = Str(a, "out");
  WritePdf(*q, o);
  return V(o);
}

EncodableValue Crop(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  auto m = Get(a, "margins") ? Map(*Get(a, "margins")) : EncodableMap{};
  auto only = IntList(a, "pages");
  auto pages = Pages(*q);
  for (int i = 0; i < (int)pages.size(); i++) {
    if (only && std::find(only->begin(), only->end(), i) == only->end()) continue;
    auto& page = pages[i];
    auto box = Box(page);
    double l = Dbl(m, "l"), t = Dbl(m, "t"), r = Dbl(m, "r"), b = Dbl(m, "b");
    // Visual margins (upright page) to margins on the page's own, unrotated box.
    switch (Rotation(page)) {
      case 90: std::tie(l, t, r, b) = std::make_tuple(t, r, b, l); break;
      case 180: std::tie(l, t, r, b) = std::make_tuple(r, b, l, t); break;
      case 270: std::tie(l, t, r, b) = std::make_tuple(b, l, t, r); break;
      default: break;
    }
    double w = box.urx - box.llx, h = box.ury - box.lly;
    double x0 = box.llx + w * l, y0 = box.lly + h * b;
    QPDFObjectHandle::Rectangle nr(x0, y0, x0 + w * std::max(0.05, 1 - l - r), y0 + h * std::max(0.05, 1 - t - b));
    page.getObjectHandle().replaceKey("/CropBox", QPDFObjectHandle::newFromRectangle(nr));
    page.getObjectHandle().replaceKey("/MediaBox", QPDFObjectHandle::newFromRectangle(nr));
  }
  std::string o = Str(a, "out");
  WritePdf(*q, o);
  return V(o);
}

std::string PdfDateToIso(const std::string& d) {
  // D:YYYYMMDDHHmmSS... -> YYYY-MM-DDTHH:mm:SSZ (best effort)
  std::string s = d.rfind("D:", 0) == 0 ? d.substr(2) : d;
  if (s.size() < 8) return d;
  auto part = [&](size_t at, size_t n, const char* def) { return s.size() >= at + n ? s.substr(at, n) : std::string(def); };
  return part(0, 4, "0000") + "-" + part(4, 2, "01") + "-" + part(6, 2, "01") + "T" + part(8, 2, "00") + ":" + part(10, 2, "00") + ":" +
         part(12, 2, "00") + "Z";
}

EncodableValue Metadata(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  auto info = q->getTrailer().getKey("/Info");
  auto s = [&](const char* k) -> std::string {
    if (!info.isDictionary()) return "";
    auto v = info.getKey(k);
    return v.isString() ? v.getUTF8Value() : "";
  };
  return EncodableValue(EncodableMap{
      {V("title"), V(s("/Title"))},
      {V("author"), V(s("/Author"))},
      {V("subject"), V(s("/Subject"))},
      {V("keywords"), V(s("/Keywords"))},
      {V("creator"), V(s("/Creator"))},
      {V("producer"), V(s("/Producer"))},
      {V("created"), V(s("/CreationDate").empty() ? "" : PdfDateToIso(s("/CreationDate")))},
      {V("modified"), V(s("/ModDate").empty() ? "" : PdfDateToIso(s("/ModDate")))},
      {V("pages"), EncodableValue((int)Pages(*q).size())},
      {V("version"), V(q->getPDFVersion())},
      {V("encrypted"), EncodableValue(q->isEncrypted())},
  });
}

EncodableValue SetMetadata(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  auto v = Get(a, "values") ? Map(*Get(a, "values")) : EncodableMap{};
  auto info = q->makeIndirectObject(QPDFObjectHandle::newDictionary());
  auto put = [&](const char* key, const char* name) {
    auto t = Str(v, key);
    if (!t.empty()) info.replaceKey(name, QPDFObjectHandle::newUnicodeString(t));
  };
  put("title", "/Title");
  put("author", "/Author");
  put("subject", "/Subject");
  put("keywords", "/Keywords");
  info.replaceKey("/Creator", QPDFObjectHandle::newUnicodeString(Str(v, "creator")));
  info.replaceKey("/Producer", QPDFObjectHandle::newUnicodeString(Str(v, "producer")));
  q->getTrailer().replaceKey("/Info", info);
  q->getRoot().removeKey("/Metadata");  // the XMP copy of the old details goes too
  std::string o = Str(a, "out");
  WritePdf(*q, o);
  return V(o);
}

// ---------- Pictures (WIC) ----------

struct Pixels {
  UINT width = 0, height = 0;
  std::vector<uint8_t> bgra;  // straight (not premultiplied) BGRA
};

ComPtr<IWICImagingFactory> Wic() {
  ComPtr<IWICImagingFactory> f;
  Check(::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&f)), "Picture engine unavailable");
  return f;
}

ComPtr<IWICBitmapFrameDecode> DecodeFrame(IWICImagingFactory* f, const std::wstring& path) {
  ComPtr<IWICBitmapDecoder> dec;
  if (FAILED(f->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &dec)))
    throw JobError{"unreadable", "This image can't be opened."};
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(dec->GetFrame(0, &frame))) throw JobError{"unreadable", "This image can't be opened."};
  return frame;
}

bool QueryProp(IWICBitmapFrameDecode* frame, std::initializer_list<const wchar_t*> names, PROPVARIANT* out) {
  ComPtr<IWICMetadataQueryReader> q;
  if (FAILED(frame->GetMetadataQueryReader(&q))) return false;
  for (auto n : names) {
    ::PropVariantInit(out);
    if (SUCCEEDED(q->GetMetadataByName(n, out)) && out->vt != VT_EMPTY) return true;
    ::PropVariantClear(out);
  }
  return false;
}

int Orientation(IWICBitmapFrameDecode* frame) {
  PROPVARIANT v;
  if (!QueryProp(frame, {L"System.Photo.Orientation", L"/app1/ifd/{ushort=274}", L"/ifd/{ushort=274}"}, &v)) return 1;
  int o = 1;
  if (v.vt == VT_UI2) o = v.uiVal;
  else if (v.vt == VT_UI4) o = (int)v.ulVal;
  else if (v.vt == VT_I4) o = v.lVal;
  ::PropVariantClear(&v);
  return (o >= 1 && o <= 8) ? o : 1;
}

WICBitmapTransformOptions OrientationTransform(int o) {
  switch (o) {
    case 2: return WICBitmapTransformFlipHorizontal;
    case 3: return WICBitmapTransformRotate180;
    case 4: return WICBitmapTransformFlipVertical;
    case 5: return (WICBitmapTransformOptions)(WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal);
    case 6: return WICBitmapTransformRotate90;
    case 7: return (WICBitmapTransformOptions)(WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal);
    case 8: return WICBitmapTransformRotate270;
    default: return WICBitmapTransformRotate0;
  }
}

WICBitmapTransformOptions Turn(int degrees) {
  switch (((degrees % 360) + 360) % 360) {
    case 90: return WICBitmapTransformRotate90;
    case 180: return WICBitmapTransformRotate180;
    case 270: return WICBitmapTransformRotate270;
    default: return WICBitmapTransformRotate0;
  }
}

ComPtr<IWICBitmapSource> Transform(IWICImagingFactory* f, IWICBitmapSource* src, WICBitmapTransformOptions t) {
  if (t == WICBitmapTransformRotate0) return ComPtr<IWICBitmapSource>(src);
  // Flip/rotate needs a format it supports: go through 32bpp straight BGRA.
  ComPtr<IWICFormatConverter> conv;
  Check(f->CreateFormatConverter(&conv), "convert");
  Check(conv->Initialize(src, GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom), "convert");
  ComPtr<IWICBitmapFlipRotator> rot;
  Check(f->CreateBitmapFlipRotator(&rot), "rotate");
  Check(rot->Initialize(conv.Get(), t), "rotate");
  // Materialise, so later steps don't re-run the rotation per scanline.
  ComPtr<IWICBitmap> bmp;
  Check(f->CreateBitmapFromSource(rot.Get(), WICBitmapCacheOnLoad, &bmp), "rotate");
  return bmp;
}

ComPtr<IWICBitmapSource> Scale(IWICImagingFactory* f, IWICBitmapSource* src, UINT w, UINT h) {
  UINT sw, sh;
  src->GetSize(&sw, &sh);
  if (sw == w && sh == h) return ComPtr<IWICBitmapSource>(src);
  ComPtr<IWICBitmapScaler> s;
  Check(f->CreateBitmapScaler(&s), "scale");
  Check(s->Initialize(src, std::max(1u, w), std::max(1u, h), WICBitmapInterpolationModeHighQualityCubic), "scale");
  return s;
}

Pixels Read(IWICImagingFactory* f, IWICBitmapSource* src) {
  ComPtr<IWICFormatConverter> conv;
  Check(f->CreateFormatConverter(&conv), "convert");
  Check(conv->Initialize(src, GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom), "convert");
  Pixels p;
  conv->GetSize(&p.width, &p.height);
  p.bgra.resize((size_t)p.width * p.height * 4);
  Check(conv->CopyPixels(nullptr, p.width * 4, (UINT)p.bgra.size(), p.bgra.data()), "read pixels");
  return p;
}

// Writes BGRA pixels as JPG (on white: JPEG has no transparency) or PNG, to a file or to memory.
void Encode(IWICImagingFactory* f, const Pixels& p, const std::string& format, double quality, int dpi, IStream* to) {
  bool png = format == "png";
  if (!png && format != "jpg" && format != "jpeg") {
    std::string up = format;
    std::transform(up.begin(), up.end(), up.begin(), ::toupper);
    throw JobError{"unsupported", "This computer can't save " + up + " images."};
  }
  ComPtr<IWICBitmapEncoder> enc;
  Check(f->CreateEncoder(png ? GUID_ContainerFormatPng : GUID_ContainerFormatJpeg, nullptr, &enc), "encoder");
  Check(enc->Initialize(to, WICBitmapEncoderNoCache), "encoder");
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> props;
  Check(enc->CreateNewFrame(&frame, &props), "frame");
  if (!png) {
    PROPBAG2 opt = {};
    wchar_t name[] = L"ImageQuality";
    opt.pstrName = name;
    VARIANT v;
    ::VariantInit(&v);
    v.vt = VT_R4;
    v.fltVal = (float)std::clamp(quality, 0.0, 1.0);
    props->Write(1, &opt, &v);
  }
  Check(frame->Initialize(props.Get()), "frame");
  Check(frame->SetSize(p.width, p.height), "frame");
  if (dpi > 0) frame->SetResolution(dpi, dpi);
  if (png) {
    WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
    Check(frame->SetPixelFormat(&fmt), "format");
    Check(frame->WritePixels(p.height, p.width * 4, (UINT)p.bgra.size(), const_cast<BYTE*>(p.bgra.data())), "write");
  } else {
    std::vector<uint8_t> bgr((size_t)p.width * p.height * 3);
    for (size_t i = 0, j = 0; i < p.bgra.size(); i += 4, j += 3) {
      unsigned al = p.bgra[i + 3];
      for (int c = 0; c < 3; c++) bgr[j + c] = (uint8_t)((p.bgra[i + c] * al + 255 * (255 - al)) / 255);
    }
    WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
    Check(frame->SetPixelFormat(&fmt), "format");
    Check(frame->WritePixels(p.height, p.width * 3, (UINT)bgr.size(), bgr.data()), "write");
  }
  Check(frame->Commit(), "commit");
  Check(enc->Commit(), "commit");
}

void EncodeToFile(IWICImagingFactory* f, const Pixels& p, const std::string& format, double quality, int dpi, const std::string& out) {
  Remove(out);
  ComPtr<IWICStream> s;
  Check(f->CreateStream(&s), "stream");
  if (FAILED(s->InitializeFromFilename(Wide(out).c_str(), GENERIC_WRITE))) throw JobError{"writeFailed", "Couldn't save the image."};
  Encode(f, p, format, quality, dpi, s.Get());
}

std::string EncodeToMemory(IWICImagingFactory* f, const Pixels& p, const std::string& format, double quality) {
  ComPtr<IStream> s;
  Check(::CreateStreamOnHGlobal(nullptr, TRUE, &s), "memory");
  Encode(f, p, format, quality, 0, s.Get());
  HGLOBAL h;
  Check(::GetHGlobalFromStream(s.Get(), &h), "memory");
  STATSTG st;
  s->Stat(&st, STATFLAG_NONAME);
  auto* data = static_cast<const char*>(::GlobalLock(h));
  std::string out(data, (size_t)st.cbSize.QuadPart);
  ::GlobalUnlock(h);
  return out;
}

EncodableValue ImageResult(const std::string& out, UINT w, UINT h) {
  return EncodableValue(EncodableMap{{V("out"), V(out)}, {V("width"), EncodableValue((int)w)}, {V("height"), EncodableValue((int)h)},
                                     {V("bytes"), EncodableValue(FileSize(out))}});
}

EncodableValue ImageInfo(const EncodableMap& a) {
  std::string path = Str(a, "path");
  auto f = Wic();
  auto frame = DecodeFrame(f.Get(), Wide(path));
  UINT w, h;
  frame->GetSize(&w, &h);
  if (Orientation(frame.Get()) >= 5) std::swap(w, h);
  PROPVARIANT v;
  bool gps = QueryProp(frame.Get(), {L"System.GPS.Latitude", L"/app1/ifd/gps/{ushort=2}"}, &v);
  if (gps) ::PropVariantClear(&v);
  return EncodableValue(EncodableMap{{V("width"), EncodableValue((int)w)}, {V("height"), EncodableValue((int)h)},
                                     {V("bytes"), EncodableValue(FileSize(path))}, {V("hasLocation"), EncodableValue(gps)}});
}

// format jpg|png, quality 0-1, maxSide, rotate (clockwise degrees), width x height (centre crop), dpi.
// Location and camera details are always left out (a fresh file, upright).
EncodableValue Image(const EncodableMap& a) {
  std::string path = Str(a, "path"), out = Str(a, "out"), format = Str(a, "format", "jpg");
  auto f = Wic();
  auto frame = DecodeFrame(f.Get(), Wide(path));
  ComPtr<IWICBitmapSource> src = frame;
  UINT w, h;
  frame->GetSize(&w, &h);
  int orient = Orientation(frame.Get());
  // Downscale first (cheapest), then turn.
  int64_t maxSide = Int(a, "maxSide", 0);
  if (maxSide > 0 && std::max(w, h) > (UINT)maxSide) {
    double s = (double)maxSide / std::max(w, h);
    src = Scale(f.Get(), src.Get(), (UINT)std::lround(w * s), (UINT)std::lround(h * s));
  }
  src = Transform(f.Get(), src.Get(), OrientationTransform(orient));
  src = Transform(f.Get(), src.Get(), Turn((int)Int(a, "rotate", 0)));
  int64_t ew = Int(a, "width", 0), eh = Int(a, "height", 0);
  Pixels px;
  if (ew > 0 && eh > 0) {
    // Cover exactly ew x eh and trim the overflow evenly.
    src->GetSize(&w, &h);
    double s = std::max((double)ew / w, (double)eh / h);
    UINT sw = std::max((UINT)ew, (UINT)std::ceil(w * s)), sh = std::max((UINT)eh, (UINT)std::ceil(h * s));
    auto scaled = Scale(f.Get(), src.Get(), sw, sh);
    ComPtr<IWICBitmapClipper> clip;
    Check(f->CreateBitmapClipper(&clip), "crop");
    WICRect r = {(INT)((sw - ew) / 2), (INT)((sh - eh) / 2), (INT)ew, (INT)eh};
    Check(clip->Initialize(scaled.Get(), &r), "crop");
    px = Read(f.Get(), clip.Get());
  } else {
    px = Read(f.Get(), src.Get());
  }
  EncodeToFile(f.Get(), px, format, Dbl(a, "quality", 0.85), (int)Int(a, "dpi", 0), out);
  return ImageResult(out, px.width, px.height);
}

// Raw pixels written by Flutter: premultiplied RGBA, or straight BGRA from PDFium when "bgra" is set.
EncodableValue EncodeRgba(const EncodableMap& a) {
  std::string raw = Str(a, "raw"), out = Str(a, "out");
  int w = (int)Int(a, "width"), h = (int)Int(a, "height");
  std::ifstream in(Wide(raw), std::ios::binary);
  std::vector<uint8_t> data((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
  if (w <= 0 || h <= 0 || data.size() < (size_t)w * h * 4) throw JobError{"failed", "Couldn't make the image."};
  Pixels p;
  p.width = w;
  p.height = h;
  p.bgra.resize((size_t)w * h * 4);
  bool bgra = Bool(a, "bgra");
  for (size_t i = 0; i < p.bgra.size(); i += 4) {
    uint8_t r = data[i], g = data[i + 1], b = data[i + 2], al = data[i + 3];
    if (bgra) std::swap(r, b);
    if (!bgra && al > 0 && al < 255) {  // un-premultiply
      r = (uint8_t)std::min(255, r * 255 / al);
      g = (uint8_t)std::min(255, g * 255 / al);
      b = (uint8_t)std::min(255, b * 255 / al);
    }
    p.bgra[i] = b;
    p.bgra[i + 1] = g;
    p.bgra[i + 2] = r;
    p.bgra[i + 3] = al;
  }
  auto f = Wic();
  EncodeToFile(f.Get(), p, Str(a, "format", "jpg"), Dbl(a, "quality", 0.9), (int)Int(a, "dpi", 0), out);
  return ImageResult(out, p.width, p.height);
}

std::string PropText(const PROPVARIANT& v) {
  switch (v.vt) {
    case VT_LPSTR: return v.pszVal ? v.pszVal : "";
    case VT_LPWSTR: return v.pwszVal ? Utf8(v.pwszVal) : "";
    case VT_UI2: return std::to_string(v.uiVal);
    case VT_UI4: return std::to_string(v.ulVal);
    case VT_I4: return std::to_string(v.lVal);
    case VT_R8: return std::to_string(v.dblVal);
    case VT_FILETIME: {
      SYSTEMTIME st;
      ::FileTimeToSystemTime(&v.filetime, &st);
      char buf[32];
      snprintf(buf, sizeof buf, "%04d:%02d:%02d %02d:%02d:%02d", st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
      return buf;
    }
    default: return "";
  }
}

// EXIF rationals packed as UI8: numerator in the low 32 bits, denominator in the high.
double Degrees(const PROPVARIANT& v) {
  if (v.vt != (VT_VECTOR | VT_UI8) || v.cauh.cElems < 3) return NAN;
  double parts[3];
  for (int i = 0; i < 3; i++) {
    uint64_t x = v.cauh.pElems[i].QuadPart;
    double num = (double)(x & 0xFFFFFFFF), den = (double)(x >> 32);
    parts[i] = den == 0 ? 0 : num / den;
  }
  return parts[0] + parts[1] / 60 + parts[2] / 3600;
}

EncodableValue ImageMeta(const EncodableMap& a) {
  auto f = Wic();
  auto frame = DecodeFrame(f.Get(), Wide(Str(a, "path")));
  EncodableMap m;
  UINT w, h;
  frame->GetSize(&w, &h);
  m[V("Width")] = V(std::to_string(w));
  m[V("Height")] = V(std::to_string(h));
  double dx, dy;
  if (SUCCEEDED(frame->GetResolution(&dx, &dy)) && dx > 0) m[V("DPI")] = V(std::to_string((int)std::lround(dx)));
  m[V("Orientation")] = V(std::to_string(Orientation(frame.Get())));
  auto put = [&](const char* label, std::initializer_list<const wchar_t*> names) {
    PROPVARIANT v;
    if (!QueryProp(frame.Get(), names, &v)) return;
    auto s = PropText(v);
    ::PropVariantClear(&v);
    if (!s.empty()) m[V(label)] = V(s);
  };
  put("Taken", {L"/app1/ifd/exif/{ushort=36867}", L"System.Photo.DateTaken"});
  put("Camera make", {L"System.Photo.CameraManufacturer", L"/app1/ifd/{ushort=271}"});
  put("Camera model", {L"System.Photo.CameraModel", L"/app1/ifd/{ushort=272}"});
  put("Software", {L"System.ApplicationName", L"/app1/ifd/{ushort=305}"});
  PROPVARIANT lat, lon;
  if (QueryProp(frame.Get(), {L"/app1/ifd/gps/{ushort=2}"}, &lat)) {
    if (QueryProp(frame.Get(), {L"/app1/ifd/gps/{ushort=4}"}, &lon)) {
      double la = Degrees(lat), lo = Degrees(lon);
      PROPVARIANT ref;
      if (QueryProp(frame.Get(), {L"/app1/ifd/gps/{ushort=1}"}, &ref)) {
        if (PropText(ref) == "S") la = -la;
        ::PropVariantClear(&ref);
      }
      if (QueryProp(frame.Get(), {L"/app1/ifd/gps/{ushort=3}"}, &ref)) {
        if (PropText(ref) == "W") lo = -lo;
        ::PropVariantClear(&ref);
      }
      if (!std::isnan(la) && !std::isnan(lo)) {
        char buf[64];
        snprintf(buf, sizeof buf, "%.5f, %.5f", la, lo);
        m[V("Location")] = V(buf);
      }
      ::PropVariantClear(&lon);
    }
    ::PropVariantClear(&lat);
  }
  return EncodableValue(m);
}

// ---------- PDF images: compress and extract ----------

struct PdfPicture {
  Pixels px;
  bool ok = false;
};

// Decodes an image XObject to pixels: JPEGs through WIC, 8-bit RGB / grey through qpdf's filters.
PdfPicture DecodePdfImage(IWICImagingFactory* f, QPDFObjectHandle& img) {
  PdfPicture out;
  auto dict = img.getDict();
  if (dict.getKey("/ImageMask").isBool() && dict.getKey("/ImageMask").getBoolValue()) return out;
  auto filter = dict.getKey("/Filter");
  std::string filterName = filter.isName() ? filter.getName() : (filter.isArray() && filter.getArrayNItems() == 1 && filter.getArrayItem(0).isName() ? filter.getArrayItem(0).getName() : "");
  auto cs = dict.getKey("/ColorSpace");
  int comps = 0;
  if (cs.isName()) {
    if (cs.getName() == "/DeviceRGB") comps = 3;
    if (cs.getName() == "/DeviceGray") comps = 1;
  } else if (cs.isArray() && cs.getArrayNItems() == 2 && cs.getArrayItem(0).isName() && cs.getArrayItem(0).getName() == "/ICCBased") {
    auto n = cs.getArrayItem(1).isStream() ? cs.getArrayItem(1).getDict().getKey("/N") : QPDFObjectHandle::newNull();
    if (n.isInteger() && (n.getIntValue() == 3 || n.getIntValue() == 1)) comps = (int)n.getIntValue();
  }
  if (comps == 0) return out;  // CMYK, Indexed, Lab…: left as they are
  if (dict.hasKey("/Decode")) return out;
  if (filterName == "/DCTDecode") {
    auto raw = img.getRawStreamData();
    ComPtr<IWICStream> s;
    if (FAILED(f->CreateStream(&s))) return out;
    if (FAILED(s->InitializeFromMemory(raw->getBuffer(), (DWORD)raw->getSize()))) return out;
    ComPtr<IWICBitmapDecoder> dec;
    if (FAILED(f->CreateDecoderFromStream(s.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &dec))) return out;
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(dec->GetFrame(0, &frame))) return out;
    out.px = Read(f, frame.Get());
    out.ok = true;
    return out;
  }
  auto bpc = dict.getKey("/BitsPerComponent");
  if (!bpc.isInteger() || bpc.getIntValue() != 8) return out;
  auto wv = dict.getKey("/Width"), hv = dict.getKey("/Height");
  if (!wv.isInteger() || !hv.isInteger()) return out;
  UINT w = (UINT)wv.getIntValue(), h = (UINT)hv.getIntValue();
  std::shared_ptr<Buffer> data;
  try {
    data = img.getStreamData(qpdf_dl_generalized);
  } catch (std::exception&) {
    return out;
  }
  if (!data || data->getSize() < (size_t)w * h * comps) return out;
  const uint8_t* d = data->getBuffer();
  out.px.width = w;
  out.px.height = h;
  out.px.bgra.resize((size_t)w * h * 4);
  for (size_t i = 0, n = (size_t)w * h; i < n; i++) {
    uint8_t r = d[i * comps], g = comps == 3 ? d[i * comps + 1] : r, b = comps == 3 ? d[i * comps + 2] : r;
    out.px.bgra[i * 4] = b;
    out.px.bgra[i * 4 + 1] = g;
    out.px.bgra[i * 4 + 2] = r;
    out.px.bgra[i * 4 + 3] = 255;
  }
  out.ok = true;
  return out;
}

Pixels Downscale(IWICImagingFactory* f, const Pixels& p, UINT maxSide) {
  if (maxSide == 0 || std::max(p.width, p.height) <= maxSide) return p;
  ComPtr<IWICBitmap> bmp;
  Check(f->CreateBitmapFromMemory(p.width, p.height, GUID_WICPixelFormat32bppBGRA, p.width * 4, (UINT)p.bgra.size(), const_cast<BYTE*>(p.bgra.data()), &bmp), "bitmap");
  double s = (double)maxSide / std::max(p.width, p.height);
  auto scaled = Scale(f, bmp.Get(), std::max(1u, (UINT)std::lround(p.width * s)), std::max(1u, (UINT)std::lround(p.height * s)));
  return Read(f, scaled.Get());
}

// Re-encodes every picture inside the PDF as a smaller JPEG; text and vector art are untouched.
// light: same size, quality 0.8. medium: at most 1600 px, 0.7. strong: at most 1000 px, 0.5.
EncodableValue Compress(const EncodableMap& a) {
  std::string path = Str(a, "path"), out = Str(a, "out"), level = Str(a, "level", "medium");
  auto q = OpenPdf(path, Str(a, "password"));
  UINT maxSide = level == "light" ? 0 : (level == "strong" ? 1000 : 1600);
  double quality = level == "light" ? 0.8 : (level == "strong" ? 0.5 : 0.7);
  auto f = Wic();
  std::set<QPDFObjGen> seen;
  for (auto& page : Pages(*q)) {
    page.forEachImage(true, [&](QPDFObjectHandle& img, QPDFObjectHandle&, std::string const&) {
      if (!seen.insert(img.getObjGen()).second) return;
      try {
        auto pic = DecodePdfImage(f.Get(), img);
        if (!pic.ok || pic.px.width < 16 || pic.px.height < 16) return;
        auto shrunk = Downscale(f.Get(), pic.px, maxSide);
        auto jpg = EncodeToMemory(f.Get(), shrunk, "jpg", quality);
        auto before = img.getRawStreamData();
        if (jpg.size() >= before->getSize()) return;  // only ever smaller
        img.replaceStreamData(jpg, QPDFObjectHandle::newName("/DCTDecode"), QPDFObjectHandle::newNull());
        auto dict = img.getDict();
        dict.replaceKey("/Width", QPDFObjectHandle::newInteger(shrunk.width));
        dict.replaceKey("/Height", QPDFObjectHandle::newInteger(shrunk.height));
        dict.replaceKey("/BitsPerComponent", QPDFObjectHandle::newInteger(8));
        dict.replaceKey("/ColorSpace", QPDFObjectHandle::newName("/DeviceRGB"));
        dict.removeKey("/DecodeParms");
      } catch (...) {
        // A picture OffDoc can't re-encode is kept as it was.
      }
    });
  }
  WritePdf(*q, out, [](QPDFWriter& w) { w.setRecompressFlate(true); });
  return EncodableValue(EncodableMap{{V("out"), V(out)}, {V("before"), EncodableValue(FileSize(path))}, {V("after"), EncodableValue(FileSize(out))}});
}

EncodableValue ExtractImages(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  std::string dir = Str(a, "outDir"), base = Str(a, "base");
  auto f = Wic();
  EncodableList outs;
  std::set<QPDFObjGen> seen;
  for (auto& page : Pages(*q)) {
    page.forEachImage(true, [&](QPDFObjectHandle& img, QPDFObjectHandle&, std::string const&) {
      if (!seen.insert(img.getObjGen()).second) return;
      try {
        auto dict = img.getDict();
        auto wv = dict.getKey("/Width"), hv = dict.getKey("/Height");
        if (!wv.isInteger() || !hv.isInteger() || wv.getIntValue() < 32 || hv.getIntValue() < 32) return;
        auto filter = dict.getKey("/Filter");
        std::string fn = filter.isName() ? filter.getName() : "";
        std::string n = std::to_string(outs.size() + 1);
        if (fn == "/DCTDecode" || fn == "/JPXDecode") {
          // Exactly as stored: full quality.
          auto raw = img.getRawStreamData();
          std::string file = Join(dir, base + " image " + n + (fn == "/DCTDecode" ? ".jpg" : ".jp2"));
          std::ofstream o(Wide(file), std::ios::binary);
          if (!o) return;
          o.write(reinterpret_cast<const char*>(raw->getBuffer()), raw->getSize());
          if (o) outs.push_back(V(file));
          return;
        }
        auto pic = DecodePdfImage(f.Get(), img);
        if (!pic.ok) return;
        std::string file = Join(dir, base + " image " + n + ".png");
        EncodeToFile(f.Get(), pic.px, "png", 1, 0, file);
        outs.push_back(V(file));
      } catch (...) {
      }
    });
  }
  return EncodableValue(outs);
}

// ---------- Stamp: text, pictures, boxes and page numbers over pages (pages stay vector) ----------

// Helvetica and Helvetica-Bold advance widths (1/1000 em) for WinAnsi 32-126.
const short kHelv[95] = {278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556,
                         556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778,
                         722, 278, 500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278,
                         278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
                         556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584};
const short kHelvBold[95] = {278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556,
                             556, 556, 556, 556, 556, 556, 333, 333, 584, 584, 584, 611, 975, 722, 722, 722, 722, 667, 611, 778,
                             722, 278, 556, 722, 611, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 333,
                             278, 333, 584, 556, 333, 556, 611, 556, 611, 556, 333, 611, 611, 278, 278, 556, 278, 889, 611, 611,
                             611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500, 389, 280, 389, 584};

// UTF-8 to the WinAnsi bytes the standard fonts use; characters they don't have become "?".
std::string WinAnsi(const std::string& utf8) {
  auto w = Wide(utf8);
  std::string out;
  for (wchar_t c : w) {
    if (c >= 32 && c < 127) out += (char)c;
    else if (c >= 0xA0 && c <= 0xFF) out += (char)c;
    else if (c == 0x20AC) out += (char)0x80;
    else if (c == 0x2013) out += (char)0x96;
    else if (c == 0x2014) out += (char)0x97;
    else if (c == 0x2018) out += (char)0x91;
    else if (c == 0x2019) out += (char)0x92;
    else if (c == 0x201C) out += (char)0x93;
    else if (c == 0x201D) out += (char)0x94;
    else if (c == 0x2022) out += (char)0x95;
    else out += '?';
  }
  return out;
}

double TextWidth(const std::string& ansi, bool bold, double size) {
  double units = 0;
  for (unsigned char c : ansi) units += (c >= 32 && c < 127) ? (bold ? kHelvBold : kHelv)[c - 32] : 556;
  return units * size / 1000;
}

std::string PdfString(const std::string& bytes) {
  std::string s = "(";
  for (unsigned char c : bytes) {
    if (c == '(' || c == ')' || c == '\\') s += '\\';
    s += (char)c;
  }
  return s + ")";
}

std::string Num(double v) {
  char buf[32];
  snprintf(buf, sizeof buf, "%.4f", v);
  std::string s = buf;
  while (!s.empty() && s.back() == '0') s.pop_back();
  if (!s.empty() && s.back() == '.') s.pop_back();
  return s.empty() || s == "-" ? "0" : s;
}

QPDFObjectHandle SubDict(QPDFObjectHandle res, const char* key) {
  auto d = res.getKey(key);
  if (!d.isDictionary()) {
    d = QPDFObjectHandle::newDictionary();
    res.replaceKey(key, d);
  }
  return res.getKey(key);
}

EncodableValue Stamp(const EncodableMap& a) {
  auto q = OpenPdf(Str(a, "path"), Str(a, "password"));
  auto overlays = List(a, "overlays");
  auto pages = Pages(*q);
  int total = (int)pages.size();
  auto f = Wic();

  // Shared resources: two fonts, one picture XObject per image file, one opacity state per value.
  auto font = [&](const char* base) {
    auto d = QPDFObjectHandle::newDictionary();
    d.replaceKey("/Type", QPDFObjectHandle::newName("/Font"));
    d.replaceKey("/Subtype", QPDFObjectHandle::newName("/Type1"));
    d.replaceKey("/BaseFont", QPDFObjectHandle::newName(base));
    d.replaceKey("/Encoding", QPDFObjectHandle::newName("/WinAnsiEncoding"));
    return q->makeIndirectObject(d);
  };
  auto regular = font("/Helvetica"), bold = font("/Helvetica-Bold");
  std::map<std::string, std::pair<QPDFObjectHandle, double>> images;  // path -> (xobject, h/w)
  for (auto& ov : overlays) {
    auto o = Map(ov);
    auto p = Str(o, "imagePath");
    if (p.empty() || images.count(p)) continue;
    try {
      auto frame = DecodeFrame(f.Get(), Wide(p));
      ComPtr<IWICBitmapSource> src = Transform(f.Get(), frame.Get(), OrientationTransform(Orientation(frame.Get())));
      auto px = Read(f.Get(), src.Get());
      std::string rgb, alpha;
      rgb.resize((size_t)px.width * px.height * 3);
      alpha.resize((size_t)px.width * px.height);
      bool see = false;
      for (size_t i = 0, n = (size_t)px.width * px.height; i < n; i++) {
        rgb[i * 3] = (char)px.bgra[i * 4 + 2];
        rgb[i * 3 + 1] = (char)px.bgra[i * 4 + 1];
        rgb[i * 3 + 2] = (char)px.bgra[i * 4];
        alpha[i] = (char)px.bgra[i * 4 + 3];
        if (px.bgra[i * 4 + 3] != 255) see = true;
      }
      auto stream = QPDFObjectHandle::newStream(q.get(), rgb);
      auto d = stream.getDict();
      d.replaceKey("/Type", QPDFObjectHandle::newName("/XObject"));
      d.replaceKey("/Subtype", QPDFObjectHandle::newName("/Image"));
      d.replaceKey("/Width", QPDFObjectHandle::newInteger(px.width));
      d.replaceKey("/Height", QPDFObjectHandle::newInteger(px.height));
      d.replaceKey("/ColorSpace", QPDFObjectHandle::newName("/DeviceRGB"));
      d.replaceKey("/BitsPerComponent", QPDFObjectHandle::newInteger(8));
      if (see) {
        auto mask = QPDFObjectHandle::newStream(q.get(), alpha);
        auto md = mask.getDict();
        md.replaceKey("/Type", QPDFObjectHandle::newName("/XObject"));
        md.replaceKey("/Subtype", QPDFObjectHandle::newName("/Image"));
        md.replaceKey("/Width", QPDFObjectHandle::newInteger(px.width));
        md.replaceKey("/Height", QPDFObjectHandle::newInteger(px.height));
        md.replaceKey("/ColorSpace", QPDFObjectHandle::newName("/DeviceGray"));
        md.replaceKey("/BitsPerComponent", QPDFObjectHandle::newInteger(8));
        d.replaceKey("/SMask", mask);
      }
      images[p] = {stream, (double)px.height / std::max(1u, px.width)};
    } catch (...) {
    }
  }

  for (int i = 0; i < total; i++) {
    auto& page = pages[i];
    auto box = Box(page);
    double bw = box.urx - box.llx, bh = box.ury - box.lly;
    int rot = Rotation(page);
    double W = rot % 180 == 0 ? bw : bh, H = rot % 180 == 0 ? bh : bw;
    std::ostringstream cs;
    // Upright, top-left space for this page: x right, y down, in points.
    switch (rot) {
      case 90: cs << "0 1 1 0 " << Num(box.llx) << " " << Num(box.lly) << " cm\n"; break;
      case 180: cs << "-1 0 0 1 " << Num(box.urx) << " " << Num(box.lly) << " cm\n"; break;
      case 270: cs << "0 -1 -1 0 " << Num(box.urx) << " " << Num(box.ury) << " cm\n"; break;
      default: cs << "1 0 0 -1 " << Num(box.llx) << " " << Num(box.ury) << " cm\n"; break;
    }
    bool any = false;
    QPDFObjectHandle res = page.getAttribute("/Resources", true);
    if (!res.isDictionary()) {
      page.getObjectHandle().replaceKey("/Resources", QPDFObjectHandle::newDictionary());
      res = page.getObjectHandle().getKey("/Resources");
    }
    int gsCount = 0;
    for (size_t k = 0; k < overlays.size(); k++) {
      auto o = Map(overlays[k]);
      if (auto only = IntList(o, "pages"); only && std::find(only->begin(), only->end(), i) == only->end()) continue;
      std::string kind = Str(o, "kind", "text");
      double x = Dbl(o, "x", 0.5) * W, y = Dbl(o, "y", 0.5) * H, w = Dbl(o, "w", 0.3) * W;
      double opacity = Dbl(o, "opacity", 1), angle = Dbl(o, "angle", 0) * 3.14159265358979 / 180;
      cs << "q\n" << "1 0 0 1 " << Num(x) << " " << Num(y) << " cm\n";
      // y up again, then turn clockwise by |angle| as seen on the page.
      cs << "1 0 0 -1 0 0 cm\n" << Num(std::cos(-angle)) << " " << Num(std::sin(-angle)) << " " << Num(-std::sin(-angle)) << " "
         << Num(std::cos(-angle)) << " 0 0 cm\n";
      if (opacity < 1) {
        std::string gs = "/OffDocGS" + std::to_string(++gsCount) + "x" + std::to_string(k);
        auto g = QPDFObjectHandle::newDictionary();
        g.replaceKey("/Type", QPDFObjectHandle::newName("/ExtGState"));
        g.replaceKey("/ca", QPDFObjectHandle::newReal(opacity, 3));
        g.replaceKey("/CA", QPDFObjectHandle::newReal(opacity, 3));
        SubDict(res, "/ExtGState").replaceKey(gs, g);
        cs << gs << " gs\n";
      }
      int64_t argb = Int(o, "color", kind == "rect" ? 0xFFFFEB3B : 0xFF000000);
      double r = ((argb >> 16) & 0xFF) / 255.0, gr = ((argb >> 8) & 0xFF) / 255.0, b = (argb & 0xFF) / 255.0;
      if (kind == "rect") {
        double h = Dbl(o, "h", 0.03) * H;
        cs << Num(r) << " " << Num(gr) << " " << Num(b) << " rg\n" << Num(-w / 2) << " " << Num(-h / 2) << " " << Num(w) << " " << Num(h) << " re f\n";
      } else if (kind == "image") {
        auto it = images.find(Str(o, "imagePath"));
        if (it != images.end()) {
          double given = Dbl(o, "h", 0);
          double h = given > 0 ? given * H : w * it->second.second;
          std::string name = "/OffDocIm" + std::to_string(std::distance(images.begin(), it));
          SubDict(res, "/XObject").replaceKey(name, it->second.first);
          cs << Num(w) << " 0 0 " << Num(h) << " " << Num(-w / 2) << " " << Num(-h / 2) << " cm " << name << " Do\n";
        }
      } else {
        std::string text = Str(o, "text");
        if (kind == "pageNumber") {
          if (text.empty()) {
            text = std::to_string(i + 1);
          } else {
            for (size_t p; (p = text.find("{n}")) != std::string::npos;) text.replace(p, 3, std::to_string(i + 1));
            for (size_t p; (p = text.find("{total}")) != std::string::npos;) text.replace(p, 7, std::to_string(total));
          }
        }
        bool isBold = Has(o, "bold") ? Bool(o, "bold") : kind == "text";
        double size = Dbl(o, "size", 12);
        auto ansi = WinAnsi(text);
        double tw = TextWidth(ansi, isBold, size);
        SubDict(res, "/Font").replaceKey(isBold ? "/OffDocF2" : "/OffDocF1", isBold ? bold : regular);
        // Centred on the point: half the width left, baseline a quarter em below the middle.
        cs << Num(r) << " " << Num(gr) << " " << Num(b) << " rg\nBT " << (isBold ? "/OffDocF2 " : "/OffDocF1 ") << Num(size) << " Tf "
           << Num(-tw / 2) << " " << Num(-0.2555 * size) << " Td " << PdfString(ansi) << " Tj ET\n";
      }
      cs << "Q\n";
      any = true;
    }
    if (!any) continue;
    // Wrap the old content in q/Q so its graphics state can't leak into the overlay.
    page.addPageContents(QPDFObjectHandle::newStream(q.get(), "q\n"), true);
    page.addPageContents(QPDFObjectHandle::newStream(q.get(), "Q\nq\n" + cs.str() + "Q\n"), false);
  }
  std::string o = Str(a, "out");
  WritePdf(*q, o);
  return V(o);
}

// ---------- Text recognition (Windows.Media.Ocr, on this computer) ----------

EncodableValue Ocr(const EncodableMap& a) {
  using namespace winrt::Windows::Media::Ocr;
  using namespace winrt::Windows::Graphics::Imaging;
  using namespace winrt::Windows::Storage;
  std::string script = Str(a, "script", "latin");
  OcrEngine engine{nullptr};
  if (script == "devanagari") {
    winrt::Windows::Globalization::Language hi(L"hi");
    if (OcrEngine::IsLanguageSupported(hi)) engine = OcrEngine::TryCreateFromLanguage(hi);
    if (!engine)
      throw JobError{"unsupported", "This computer can't read Hindi text yet. Add Hindi in Windows Settings > Time & language > Language, or use English."};
  } else {
    engine = OcrEngine::TryCreateFromUserProfileLanguages();
    if (!engine) engine = OcrEngine::TryCreateFromLanguage(winrt::Windows::Globalization::Language(L"en-US"));
    if (!engine) throw JobError{"unsupported", "Windows text recognition isn't installed. Add English in Settings > Time & language > Language."};
  }
  std::string all;
  for (auto& pv : List(a, "paths")) {
    if (!std::holds_alternative<std::string>(pv)) continue;
    std::wstring path = Wide(std::get<std::string>(pv));
    std::replace(path.begin(), path.end(), L'/', L'\\');
    try {
      auto file = StorageFile::GetFileFromPathAsync(path).get();
      auto stream = file.OpenAsync(FileAccessMode::Read).get();
      auto decoder = BitmapDecoder::CreateAsync(stream).get();
      BitmapTransform scale;
      uint32_t maxDim = OcrEngine::MaxImageDimension();
      uint32_t w = decoder.OrientedPixelWidth(), h = decoder.OrientedPixelHeight();
      if (w > maxDim || h > maxDim) {
        double k = (double)maxDim / std::max(w, h);
        // Scaled sizes are in the decoder's (un-oriented) frame.
        scale.ScaledWidth((uint32_t)(decoder.PixelWidth() * k));
        scale.ScaledHeight((uint32_t)(decoder.PixelHeight() * k));
      }
      auto bitmap = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied, scale,
                                                   ExifOrientationMode::RespectExifOrientation, ColorManagementMode::DoNotColorManage).get();
      auto result = engine.RecognizeAsync(bitmap).get();
      std::string page;
      for (auto const& line : result.Lines()) {
        if (!page.empty()) page += "\n";
        page += winrt::to_string(line.Text());
      }
      if (!all.empty()) all += "\n\n";
      all += page;
    } catch (winrt::hresult_error const&) {
      continue;
    }
  }
  return V(all);
}

// ---------- Linked folders (lib/core/folders.dart) ----------
// Windows apps can read any folder the person can, so a folder's "ref" is simply its path.

const std::set<std::wstring>& DocTypes() {
  static const std::set<std::wstring> t = {L"pdf", L"docx", L"xlsx", L"pptx", L"csv", L"txt", L"md", L"jpg", L"jpeg",
                                           L"png", L"heic", L"heif", L"webp", L"gif", L"tif", L"tiff", L"bmp"};
  return t;
}

void Walk(const std::wstring& root, const std::wstring& dir, int depth, EncodableList& files) {
  if (depth > 5 || files.size() >= 3000) return;
  WIN32_FIND_DATAW d;
  HANDLE h = ::FindFirstFileExW((dir + L"\\*").c_str(), FindExInfoBasic, &d, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
  if (h == INVALID_HANDLE_VALUE) return;
  do {
    std::wstring name = d.cFileName;
    if (name == L"." || name == L".." || name[0] == L'.' || (d.dwFileAttributes & (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM))) continue;
    std::wstring full = dir + L"\\" + name;
    if (d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      if (!(d.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) Walk(root, full, depth + 1, files);
      continue;
    }
    auto dot = name.rfind(L'.');
    if (dot == std::wstring::npos) continue;
    std::wstring ext = name.substr(dot + 1);
    std::transform(ext.begin(), ext.end(), ext.begin(), ::towlower);
    if (!DocTypes().count(ext)) continue;
    // Online-only cloud files (OneDrive) are listed too; reading one downloads it.
    int64_t size = ((int64_t)d.nFileSizeHigh << 32) | d.nFileSizeLow;
    int64_t ms = ((((int64_t)d.ftLastWriteTime.dwHighDateTime << 32) | d.ftLastWriteTime.dwLowDateTime) - 116444736000000000LL) / 10000;
    std::wstring sub = dir.size() > root.size() ? dir.substr(root.size() + 1) : L"";
    std::string path = Utf8(full);
    files.push_back(EncodableValue(EncodableMap{{V("id"), V(path)}, {V("path"), V(path)}, {V("name"), V(Utf8(name))},
                                                {V("folder"), V(Utf8(sub))}, {V("size"), EncodableValue(size)}, {V("modified"), EncodableValue(ms)}}));
    if (files.size() >= 3000) break;
  } while (::FindNextFileW(h, &d));
  ::FindClose(h);
}

EncodableValue ListFolder(const EncodableMap& a) {
  std::wstring root = Wide(Str(a, "ref"));
  DWORD attr = ::GetFileAttributesW(root.c_str());
  if (root.empty() || attr == INVALID_FILE_ATTRIBUTES || !(attr & FILE_ATTRIBUTE_DIRECTORY))
    return EncodableValue(EncodableMap{{V("files"), EncodableValue(EncodableList{})}, {V("lost"), EncodableValue(true)}});
  EncodableList files;
  Walk(root, root, 0, files);
  std::sort(files.begin(), files.end(), [](const EncodableValue& x, const EncodableValue& y) {
    return Int(std::get<EncodableMap>(x), "modified") > Int(std::get<EncodableMap>(y), "modified");
  });
  return EncodableValue(EncodableMap{{V("files"), EncodableValue(files)}, {V("lost"), EncodableValue(false)}});
}

EncodableValue OpenLinked(const EncodableMap& a) {
  std::string path = Str(a, "path", Str(a, "id"));
  HANDLE h = ::CreateFileW(Wide(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
  if (h == INVALID_HANDLE_VALUE) throw JobError{"unreadable", "OffDoc can't read this file."};
  ::CloseHandle(h);
  return V(path);
}

EncodableValue UnlinkFolder(const EncodableMap&) { return EncodableValue(); }

// The Windows folder picker, on the platform thread (it's a modal dialog).
EncodableValue PickFolder() {
  ComPtr<IFileOpenDialog> dlg;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dlg))))
    throw JobError{"failed", "Can't show the folder picker."};
  DWORD opts = 0;
  dlg->GetOptions(&opts);
  dlg->SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
  dlg->SetTitle(L"Link a folder");
  dlg->SetOkButtonLabel(L"Link folder");
  if (dlg->Show(g_window) != S_OK) return EncodableValue();  // cancelled
  ComPtr<IShellItem> item;
  if (FAILED(dlg->GetResult(&item))) return EncodableValue();
  PWSTR path = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) throw JobError{"failed", "OffDoc can't use this folder."};
  std::wstring p = path;
  ::CoTaskMemFree(path);
  auto slash = p.find_last_of(L"\\/");
  std::wstring name = slash == std::wstring::npos ? p : p.substr(slash + 1);
  if (name.empty()) name = p;
  return EncodableValue(EncodableMap{{V("ref"), V(Utf8(p))}, {V("name"), V(Utf8(name))}});
}

// ---------- Calls ----------

using Job = EncodableValue (*)(const EncodableMap&);

const std::map<std::string, Job>& Jobs() {
  static const std::map<std::string, Job> jobs = {
      {"info", Info},           {"merge", Merge},           {"organize", Organize},   {"split", Split},
      {"unlock", Unlock},       {"protect", Protect},       {"compress", Compress},   {"stamp", Stamp},
      {"imageInfo", ImageInfo}, {"image", Image},           {"crop", Crop},           {"extractImages", ExtractImages},
      {"repair", Repair},       {"metadata", Metadata},     {"setMetadata", SetMetadata}, {"encodeRgba", EncodeRgba},
      {"imageMeta", ImageMeta}, {"ocr", Ocr},           {"listFolder", ListFolder}, {"openLinked", OpenLinked},
      {"unlinkFolder", UnlinkFolder},
  };
  return jobs;
}

void NotifyInbox() {
  if (g_channel) g_channel->InvokeMethod("inboxChanged", nullptr);
}

void Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto& method = call.method_name();
  if (method == "takeInbox") {
    std::lock_guard<std::mutex> l(g_lock);
    EncodableList files;
    for (auto& f : g_pending) files.push_back(V(f));
    bool view = g_pendingView && g_pending.size() == 1;
    g_pending.clear();
    g_pendingView = true;
    result->Success(EncodableValue(EncodableMap{{V("files"), EncodableValue(files)}, {V("view"), EncodableValue(view)}}));
    return;
  }
  if (method == "pickFolder") {
    try {
      result->Success(PickFolder());
    } catch (JobError& e) {
      result->Error(e.code, e.message);
    }
    return;
  }
  auto it = Jobs().find(method);
  if (it == Jobs().end()) {
    // Not on Windows yet; the tools that need it are hidden here (lib/core/platform.dart).
    result->Error("unsupported", "This isn't available on Windows yet.");
    return;
  }
  EncodableMap args = call.arguments() ? Map(*call.arguments()) : EncodableMap{};
  std::shared_ptr<flutter::MethodResult<EncodableValue>> reply(result.release());
  Job job = it->second;
  // Each job on its own thread, like the concurrent queue on iOS.
  g_running++;
  std::thread([job, args = std::move(args), reply]() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    std::function<void()> send;
    try {
      auto value = job(args);
      send = [reply, value]() { reply->Success(value); };
    } catch (JobError& e) {
      send = [reply, e]() { reply->Error(e.code, e.message); };
    } catch (winrt::hresult_error const& e) {
      auto msg = winrt::to_string(e.message());
      send = [reply, msg]() { reply->Error("failed", msg); };
    } catch (std::exception& e) {
      std::string msg = e.what();
      send = [reply, msg]() { reply->Error("failed", msg); };
    } catch (...) {
      send = [reply]() { reply->Error("failed", "Something went wrong."); };
    }
    Post(std::move(send));
    winrt::uninit_apartment();
    g_running--;
  }).detach();
}

void HandleDesktop(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  if (call.method_name() == "closeWindow") {
    ::PostMessage(g_window, WM_CLOSE, 0, 0);
    result->Success();
  } else if (call.method_name() == "reveal") {
    EncodableMap args = call.arguments() ? Map(*call.arguments()) : EncodableMap{};
    std::wstring path = Wide(Str(args, "path"));
    std::replace(path.begin(), path.end(), L'/', L'\\');
    PIDLIST_ABSOLUTE pidl = nullptr;
    if (SUCCEEDED(::SHParseDisplayName(path.c_str(), nullptr, &pidl, 0, nullptr)) && pidl) {
      ::SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0);
      ::CoTaskMemFree(pidl);
    }
    result->Success();
  } else {
    result->NotImplemented();
  }
}

}  // namespace

void Register(flutter::FlutterEngine* engine, HWND window) {
  g_window = window;
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(engine->messenger(), "offdoc/native",
                                                                       &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(Handle);
  g_desktop = std::make_unique<flutter::MethodChannel<EncodableValue>>(engine->messenger(), "offdoc/desktop",
                                                                       &flutter::StandardMethodCodec::GetInstance());
  g_desktop->SetMethodCallHandler(HandleDesktop);
}

void WaitForJobs(DWORD ms) {
  for (DWORD waited = 0; g_running.load() > 0 && waited < ms; waited += 50) ::Sleep(50);
}

void DrainResults() {
  std::deque<std::function<void()>> ready;
  {
    std::lock_guard<std::mutex> l(g_lock);
    ready.swap(g_replies);
  }
  for (auto& fn : ready) fn();
}

void ReceiveFiles(const std::vector<std::wstring>& paths) {
  {
    std::lock_guard<std::mutex> l(g_lock);
    // Windows apps read files where they are: nothing is copied.
    for (auto& p : paths) {
      if (::GetFileAttributesW(p.c_str()) & FILE_ATTRIBUTE_DIRECTORY) continue;
      g_pending.push_back(Utf8(p));
    }
    if (paths.size() > 1) g_pendingView = false;
  }
  // Tell Dart on the platform thread (this may be called before the engine runs: takeInbox catches up).
  Post([]() { NotifyInbox(); });
}

}  // namespace offdoc
