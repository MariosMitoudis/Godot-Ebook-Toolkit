// Thin wrapper that lets GDScript open and draw PDFs with PDFium.
// See formats/pdf_format.gd for the friendly side of it.
#include <gdextension_interface.h>
#include <fpdf_doc.h>
#include <fpdf_edit.h>
#include <fpdf_text.h>
#include <fpdfview.h>

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

#include <algorithm>
#include <cmath>
#include <mutex>
#include <string>
#include <vector>

using namespace godot;

// PDFium is not thread-safe, not even across documents, so every call takes this lock.
static std::mutex pdfium_mutex;

class EbookPdf : public RefCounted {
	GDCLASS(EbookPdf, RefCounted)

	PackedByteArray bytes; // PDFium reads from this for as long as the document is open.
	FPDF_DOCUMENT doc = nullptr;

	void close() {
		if (doc) {
			FPDF_CloseDocument(doc);
			doc = nullptr;
		}
	}

	template <typename F>
	static String read_string(F get) {
		unsigned long size = get(nullptr, 0); // In bytes, with the ending zero.
		if (size <= 2) {
			return String();
		}
		std::vector<char16_t> buffer(size / 2 + 1, 0);
		get(buffer.data(), size);
		return String::utf16(buffer.data());
	}

	void read_outline(FPDF_BOOKMARK parent, int level, Array &out) const {
		// The limits stop damaged files whose outline loops back on itself.
		for (FPDF_BOOKMARK mark = FPDFBookmark_GetFirstChild(doc, parent);
				mark && level < 16 && out.size() < 10000;
				mark = FPDFBookmark_GetNextSibling(doc, mark)) {
			FPDF_DEST dest = FPDFBookmark_GetDest(doc, mark);
			if (!dest) {
				if (FPDF_ACTION action = FPDFBookmark_GetAction(mark)) {
					dest = FPDFAction_GetDest(doc, action);
				}
			}
			Dictionary entry;
			entry["title"] = read_string([&](void *b, unsigned long n) { return FPDFBookmark_GetTitle(mark, b, n); });
			entry["level"] = level;
			entry["href"] = to_href(dest);
			out.push_back(entry);
			read_outline(mark, level + 1, out);
		}
	}

	// "page:12:0.43" is 43% down page 12. The height is left out if the PDF doesn't say.
	String to_href(FPDF_DEST dest) const {
		int page = dest ? FPDFDest_GetDestPageIndex(doc, dest) : -1;
		if (page < 0) {
			return String();
		}
		String href = "page:" + String::num_int64(page);
		FPDF_BOOL has_x = 0, has_y = 0, has_zoom = 0;
		FS_FLOAT x = 0, y = 0, zoom = 0;
		FS_SIZEF size = { 0, 0 };
		// shortcut: ignores page rotation, add it if links in rotated pages land wrong.
		if (FPDFDest_GetLocationInPage(dest, &has_x, &has_y, &has_zoom, &x, &y, &zoom) && has_y &&
				FPDF_GetPageSizeByIndexF(doc, page, &size) && size.height > 0) {
			href += ":" + String::num(CLAMP(1.0 - y / size.height, 0.0, 1.0), 4);
		}
		return href;
	}

	// Page coordinates to a 0..1 rectangle from the top left, with rotation applied.
	static Rect2 to_rect(FPDF_PAGE page, double left, double bottom, double right, double top) {
		const int unit = 100000;
		int x1, y1, x2, y2;
		FPDF_PageToDevice(page, 0, 0, unit, unit, 0, left, top, &x1, &y1);
		FPDF_PageToDevice(page, 0, 0, unit, unit, 0, right, bottom, &x2, &y2);
		Vector2 from(std::min(x1, x2), std::min(y1, y2));
		Vector2 to(std::max(x1, x2), std::max(y1, y2));
		return Rect2(from / unit, (to - from) / unit);
	}

	static Ref<Image> to_image(FPDF_BITMAP bitmap) {
		int width = FPDFBitmap_GetWidth(bitmap);
		int height = FPDFBitmap_GetHeight(bitmap);
		int stride = FPDFBitmap_GetStride(bitmap);
		int format = FPDFBitmap_GetFormat(bitmap);
		int step = format == FPDFBitmap_Gray ? 1 : format == FPDFBitmap_BGR ? 3 : 4;
		const uint8_t *from = (const uint8_t *)FPDFBitmap_GetBuffer(bitmap);
		if (!from || width < 1 || height < 1) {
			return Ref<Image>();
		}
		PackedByteArray pixels;
		pixels.resize((int64_t)width * height * 4);
		uint8_t *to = pixels.ptrw();
		for (int y = 0; y < height; y++) {
			const uint8_t *p = from + (int64_t)y * stride;
			for (int x = 0; x < width; x++, p += step, to += 4) {
				to[0] = step == 1 ? p[0] : p[2];
				to[1] = step == 1 ? p[0] : p[1];
				to[2] = p[0];
				to[3] = format == FPDFBitmap_BGRA ? p[3] : 255;
			}
		}
		return Image::create_from_data(width, height, false, Image::FORMAT_RGBA8, pixels);
	}

	// Adds the place of every picture to out, and puts the wanted one there as an Image.
	// form is the matrix of the group the object is in.
	void read_image(FPDF_PAGE page, FPDF_PAGEOBJECT object, const FS_MATRIX &form, int depth, int wanted, Array &out) const {
		int type = FPDFPageObj_GetType(object);
		if (type == FPDF_PAGEOBJ_FORM && depth < 8) {
			FS_MATRIX m;
			if (!FPDFPageObj_GetMatrix(object, &m)) {
				return;
			}
			FS_MATRIX full = {
				m.a * form.a + m.b * form.c, m.a * form.b + m.b * form.d,
				m.c * form.a + m.d * form.c, m.c * form.b + m.d * form.d,
				m.e * form.a + m.f * form.c + form.e, m.e * form.b + m.f * form.d + form.f
			};
			int count = FPDFFormObj_CountObjects(object);
			for (int i = 0; i < count; i++) {
				read_image(page, FPDFFormObj_GetObject(object, i), full, depth + 1, wanted, out);
			}
			return;
		}
		unsigned int width = 0, height = 0;
		FS_MATRIX m;
		if (type != FPDF_PAGEOBJ_IMAGE || !FPDFImageObj_GetImagePixelSize(object, &width, &height) ||
				width < 2 || height < 2 || !FPDFPageObj_GetMatrix(object, &m)) {
			return;
		}
		// The picture is a 1x1 square moved by its own matrix, then the group's.
		double left = 1e30, bottom = 1e30, right = -1e30, top = -1e30;
		for (int i = 0; i < 4; i++) {
			double x = m.a * (i & 1) + m.c * (i >> 1) + m.e;
			double y = m.b * (i & 1) + m.d * (i >> 1) + m.f;
			double px = x * form.a + y * form.c + form.e;
			double py = x * form.b + y * form.d + form.f;
			left = std::min(left, px);
			right = std::max(right, px);
			bottom = std::min(bottom, py);
			top = std::max(top, py);
		}
		Rect2 rect = to_rect(page, left, bottom, right, top);
		if (std::hypot(m.a, m.b) <= 0 || std::hypot(m.c, m.d) <= 0) {
			return;
		}
		out.push_back(rect);
		if (out.size() - 1 != wanted) {
			return;
		}
		// PDFium draws the picture at its size on the page. Enlarge it for a moment
		// to get all of its pixels, with transparency and flips applied.
		double shown_width = std::hypot(m.a, m.b);
		double shown_height = std::hypot(m.c, m.d);
		double limit = std::min(1.0, 4096.0 / std::max(width, height));
		float sx = width * limit / shown_width;
		float sy = height * limit / shown_height;
		FS_MATRIX large = { m.a * sx, m.b * sx, m.c * sy, m.d * sy, m.e, m.f };
		FPDFPageObj_SetMatrix(object, &large);
		FPDF_BITMAP bitmap = FPDFImageObj_GetRenderedBitmap(doc, page, object);
		FPDFPageObj_SetMatrix(object, &m);
		if (!bitmap) {
			return;
		}
		Ref<Image> image = to_image(bitmap);
		FPDFBitmap_Destroy(bitmap);
		out[wanted] = image;
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("open", "bytes", "password"), &EbookPdf::open);
		ClassDB::bind_method(D_METHOD("get_page_count"), &EbookPdf::get_page_count);
		ClassDB::bind_method(D_METHOD("get_page_size", "index"), &EbookPdf::get_page_size);
		ClassDB::bind_method(D_METHOD("get_info", "key"), &EbookPdf::get_info);
		ClassDB::bind_method(D_METHOD("get_outline"), &EbookPdf::get_outline);
		ClassDB::bind_method(D_METHOD("render", "index", "size"), &EbookPdf::render);
		ClassDB::bind_method(D_METHOD("get_text_lines", "index"), &EbookPdf::get_text_lines);
		ClassDB::bind_method(D_METHOD("get_image", "index", "number"), &EbookPdf::get_image);
		ClassDB::bind_method(D_METHOD("get_image_rects", "index"), &EbookPdf::get_image_rects);
		ClassDB::bind_method(D_METHOD("get_object_count", "index"), &EbookPdf::get_object_count);
		ClassDB::bind_method(D_METHOD("get_links", "index"), &EbookPdf::get_links);
	}

public:
	~EbookPdf() {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		close();
	}

	// Returns 0, or PDFium's FPDF_ERR_* code (4 means a password is needed).
	int open(const PackedByteArray &p_bytes, const String &p_password) {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		close();
		bytes = p_bytes;
		doc = FPDF_LoadMemDocument64(bytes.ptr(), bytes.size(), p_password.utf8().get_data());
		return doc ? 0 : (int)FPDF_GetLastError();
	}

	int get_page_count() const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		return doc ? FPDF_GetPageCount(doc) : 0;
	}

	// In points (1/72 inch), with the page's rotation applied.
	Vector2 get_page_size(int p_index) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		FS_SIZEF size = { 0, 0 };
		if (doc) {
			FPDF_GetPageSizeByIndexF(doc, p_index, &size);
		}
		return Vector2(size.width, size.height);
	}

	String get_info(const String &p_key) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		if (!doc) {
			return String();
		}
		CharString key = p_key.utf8();
		return read_string([&](void *b, unsigned long n) { return FPDF_GetMetaText(doc, key.get_data(), b, n); });
	}

	Array get_outline() const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		Array out;
		if (doc) {
			read_outline(nullptr, 0, out);
		}
		return out;
	}

	// Lines of text: {text, rects, spans: [{start, end, bold, italic}], rect, baseline,
	// last_baseline, size, hyphen}. rects has one (x, y, width, height) per character.
	Array get_text_lines(int p_index) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		Array out;
		FPDF_PAGE page = doc ? FPDF_LoadPage(doc, p_index) : nullptr;
		FPDF_TEXTPAGE text = page ? FPDFText_LoadPage(page) : nullptr;
		if (text) {
			std::u32string line;
			std::vector<Rect2> rects;
			Array spans;
			bool bold = false, italic = false, hyphen = false, has_box = false;
			int span_start = 0;
			Rect2 area;
			double size = 0, first_x = 0, first_y = 0, last_x = 0, last_y = 0;
			FPDF_PAGEOBJECT styled = nullptr;
			auto end_span = [&]() {
				if ((bold || italic) && (int)line.size() > span_start) {
					Dictionary span;
					span["start"] = span_start;
					span["end"] = (int)line.size();
					span["bold"] = bold;
					span["italic"] = italic;
					spans.push_back(span);
				}
				span_start = (int)line.size();
			};
			auto end_line = [&]() {
				end_span();
				if (has_box) {
					// Spaces have no box of their own, so fill the space between letters.
					PackedVector4Array boxes;
					for (size_t i = 0; i < rects.size(); i++) {
						if (rects[i].size.y <= 0) {
							size_t next = i + 1;
							while (next < rects.size() && rects[next].size.y <= 0) {
								next++;
							}
							if (i > 0) {
								const Rect2 &before = rects[i - 1];
								double from = before.position.x + before.size.x;
								double width = next < rects.size() ? rects[next].position.x - from : 0;
								rects[i] = Rect2(from, before.position.y, width > 0 && width < 0.2 ? width : 0, before.size.y);
							} else if (next < rects.size()) {
								rects[i] = Rect2(rects[next].position, Vector2(0, rects[next].size.y));
							}
						}
						boxes.push_back(Vector4(rects[i].position.x, rects[i].position.y, rects[i].size.x, rects[i].size.y));
					}
					Dictionary entry;
					entry["text"] = String(line.c_str());
					entry["rects"] = boxes;
					entry["spans"] = spans;
					entry["rect"] = area;
					entry["baseline"] = to_rect(page, first_x, first_y, first_x, first_y).position.y;
					// Differs from the first one when a word split by a hyphen joins two lines.
					entry["last_baseline"] = to_rect(page, last_x, last_y, last_x, last_y).position.y;
					entry["size"] = size;
					entry["hyphen"] = hyphen;
					out.push_back(entry);
				}
				line.clear();
				rects.clear();
				spans = Array();
				span_start = 0;
				has_box = false;
				hyphen = false;
				size = 0;
			};
			int count = FPDFText_CountChars(text);
			for (int i = 0; i < count; i++) {
				char32_t c = FPDFText_GetUnicode(text, i);
				if (c == '\r' || c == '\n') {
					end_line();
					continue;
				}
				if (line.empty() && (c < 32 || (c >= 0xF000 && c < 0xF100)) && c != '\t') {
					c = 0x2022; // Bullets often come from symbol fonts, without a proper character.
				}
				if (FPDFText_IsHyphen(text, i) == 1 || c == 2) {
					hyphen = true; // A word split over two lines.
					continue;
				}
				if (c >= 0xDC00 && c < 0xE000 && !line.empty() && line.back() >= 0xD800 && line.back() < 0xDC00) {
					line.back() = 0x10000 + ((line.back() - 0xD800) << 10) + (c - 0xDC00);
					continue;
				}
				if ((c < 32 && c != '\t') || (c >= 0xDC00 && c < 0xE000)) {
					continue;
				}
				if (hyphen && !line.empty() && ((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z'))) {
					line += U'-'; // Belongs to the word, as in "mid-1980s".
					rects.push_back(Rect2());
				}
				hyphen = false;
				FS_RECTF box = { 0, 0, 0, 0 };
				Rect2 rect;
				if (FPDFText_IsGenerated(text, i) != 1 && c != ' ' && FPDFText_GetLooseCharBox(text, i, &box)) {
					// All characters of one text object look the same, so check it once.
					FPDF_PAGEOBJECT object = FPDFText_GetTextObject(text, i);
					if (!object || object != styled) {
						styled = object;
						int flags = 0;
						char name[256] = { 0 };
						FPDFText_GetFontInfo(text, i, name, sizeof(name) - 1, &flags);
						String font = String::utf8(name).to_lower();
						bool now_bold = FPDFText_GetFontWeight(text, i) >= 600 || font.contains("bold") || font.contains("black");
						bool now_italic = (flags & 64) || font.contains("italic") || font.contains("oblique");
						if (now_bold != bold || now_italic != italic) {
							end_span();
							bold = now_bold;
							italic = now_italic;
						}
					}
					FPDFText_GetCharOrigin(text, i, &last_x, &last_y);
					// The font size alone misses scaling, so apply the text's matrix.
					FS_MATRIX m = { 1, 0, 0, 1, 0, 0 };
					FPDFText_GetMatrix(text, i, &m);
					size = std::max(size, FPDFText_GetFontSize(text, i) * std::hypot(m.c, m.d));
					rect = to_rect(page, box.left, box.bottom, box.right, box.top);
					if (!has_box) {
						first_x = last_x;
						first_y = last_y;
						area = rect;
						has_box = true;
					} else {
						area = area.merge(rect);
					}
				}
				line += c;
				rects.push_back(rect);
			}
			end_line();
			FPDFText_ClosePage(text);
		}
		if (page) {
			FPDF_ClosePage(page);
		}
		return out;
	}

	// Links on the page: {rect, href}. See to_href for places in the document.
	Array get_links(int p_index) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		Array out;
		FPDF_PAGE page = doc ? FPDF_LoadPage(doc, p_index) : nullptr;
		if (page) {
			int at = 0;
			FPDF_LINK link = nullptr;
			while (FPDFLink_Enumerate(page, &at, &link)) {
				FS_RECTF box;
				if (!FPDFLink_GetAnnotRect(link, &box)) {
					continue;
				}
				String href;
				FPDF_DEST dest = FPDFLink_GetDest(doc, link);
				FPDF_ACTION action = dest ? nullptr : FPDFLink_GetAction(link);
				if (action && FPDFAction_GetType(action) == PDFACTION_URI) {
					unsigned long size = FPDFAction_GetURIPath(doc, action, nullptr, 0);
					std::vector<char> uri(size + 1, 0);
					FPDFAction_GetURIPath(doc, action, uri.data(), size);
					href = String::utf8(uri.data());
				} else if (action && FPDFAction_GetType(action) == PDFACTION_GOTO) {
					dest = FPDFAction_GetDest(doc, action);
				}
				if (dest) {
					href = to_href(dest);
				}
				if (!href.is_empty()) {
					Dictionary entry;
					entry["rect"] = to_rect(page, box.left, box.bottom, box.right, box.top);
					entry["href"] = href;
					out.push_back(entry);
				}
			}
			FPDF_ClosePage(page);
		}
		return out;
	}

	Array list_images(int p_index, int p_wanted) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		Array out;
		FPDF_PAGE page = doc ? FPDF_LoadPage(doc, p_index) : nullptr;
		if (page) {
			int count = FPDFPage_CountObjects(page);
			for (int i = 0; i < count; i++) {
				read_image(page, FPDFPage_GetObject(page, i), FS_MATRIX{ 1, 0, 0, 1, 0, 0 }, 0, p_wanted, out);
			}
			FPDF_ClosePage(page);
		}
		return out;
	}

	// Where the pictures on a page are.
	Array get_image_rects(int p_index) const {
		return list_images(p_index, -1);
	}

	// One of them at full size, or null.
	Ref<Image> get_image(int p_index, int p_number) const {
		Array images = list_images(p_index, p_number);
		return p_number >= 0 && p_number < images.size() ? Ref<Image>(images[p_number]) : Ref<Image>();
	}

	// Pieces of text, pictures and drawings. 0 for a blank page.
	int get_object_count(int p_index) const {
		std::lock_guard<std::mutex> lock(pdfium_mutex);
		FPDF_PAGE page = doc ? FPDF_LoadPage(doc, p_index) : nullptr;
		int count = page ? FPDFPage_CountObjects(page) : 0;
		if (page) {
			FPDF_ClosePage(page);
		}
		return count;
	}

	// Safe to call from any thread. Returns null if the page can't be drawn.
	Ref<Image> render(int p_index, const Vector2i &p_size) const {
		if (p_size.x < 1 || p_size.y < 1 || p_size.x > 16384 || p_size.y > 16384) {
			return Ref<Image>();
		}
		PackedByteArray pixels;
		pixels.resize((int64_t)p_size.x * p_size.y * 4);
		{
			std::lock_guard<std::mutex> lock(pdfium_mutex);
			FPDF_PAGE page = doc ? FPDF_LoadPage(doc, p_index) : nullptr;
			if (!page) {
				return Ref<Image>();
			}
			FPDF_BITMAP bitmap = FPDFBitmap_CreateEx(p_size.x, p_size.y, FPDFBitmap_BGRA, pixels.ptrw(), p_size.x * 4);
			if (bitmap) {
				FPDFBitmap_FillRect(bitmap, 0, 0, p_size.x, p_size.y, 0xFFFFFFFF);
				FPDF_RenderPageBitmap(bitmap, page, 0, 0, p_size.x, p_size.y, 0, FPDF_ANNOT | FPDF_REVERSE_BYTE_ORDER);
				FPDFBitmap_Destroy(bitmap);
			}
			FPDF_ClosePage(page);
			if (!bitmap) {
				return Ref<Image>();
			}
		}
		return Image::create_from_data(p_size.x, p_size.y, false, Image::FORMAT_RGBA8, pixels);
	}
};

static void initialize(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		FPDF_InitLibrary();
		GDREGISTER_CLASS(EbookPdf);
	}
}

static void uninitialize(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		FPDF_DestroyLibrary();
	}
}

extern "C" GDExtensionBool GDE_EXPORT ebook_pdf_init(GDExtensionInterfaceGetProcAddress p_get_proc_address,
		GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init(p_get_proc_address, p_library, r_initialization);
	init.register_initializer(initialize);
	init.register_terminator(uninitialize);
	init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init.init();
}
