"""Create a small, offline EPUB 2 from paragraphs of plain text."""
from html import escape
from uuid import uuid4
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED


def write_book(path, title, paragraphs):
    title = escape(title)
    body = "".join(f"<p>{escape(text)}</p>" for text in paragraphs)
    uid = "urn:uuid:" + str(uuid4())
    with ZipFile(path, "x", compression=ZIP_DEFLATED) as book:
        book.writestr("mimetype", "application/epub+zip", compress_type=ZIP_STORED)
        book.writestr("META-INF/container.xml", """<container version="1.0"
          xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
          <rootfile full-path="book.opf" media-type="application/oebps-package+xml"/>
          </rootfiles></container>""")
        book.writestr("book.opf", f"""<package version="2.0" unique-identifier="id"
          xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
          <dc:title>{title}</dc:title><dc:language>en</dc:language><dc:identifier id="id">{uid}</dc:identifier>
          </metadata><manifest><item id="article" href="article.xhtml" media-type="application/xhtml+xml"/>
          <item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>
          <spine toc="toc"><itemref idref="article"/></spine></package>""")
        book.writestr("toc.ncx", f"""<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <head><meta name="dtb:uid" content="{uid}"/></head><docTitle><text>{title}</text></docTitle>
          <navMap><navPoint id="start" playOrder="1"><navLabel><text>{title}</text></navLabel>
          <content src="article.xhtml"/></navPoint></navMap></ncx>""")
        book.writestr("article.xhtml", f"""<html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>{title}</title></head><body><h1>{title}</h1>{body}</body></html>""")
