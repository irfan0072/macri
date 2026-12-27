#!/usr/bin/env python3
"""Builds the website into site/. Standard library only.

SITE_URL, REPOSITORY (owner/name) and GOOGLE_VERIFICATION override web/site.json.
The GitHub Pages workflow sets the first two by itself.
"""
import hashlib, html, json, os, re, shutil, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
web, out = root / "web", root / "site"
config = json.loads((web / "site.json").read_text())
url = (os.environ.get("SITE_URL") or config["url"]).rstrip("/")
repository = os.environ.get("REPOSITORY") or config["repository"]
verification = os.environ.get("GOOGLE_VERIFICATION") or config["google_verification"]
github = f"https://github.com/{repository}" if repository else ""
version = re.search(r"CFBundleShortVersionString</key>\s*<string>(.*?)<", (root / "Info.plist").read_text())[1]
updated = "2026-12-27"
name = "Macri"
nav = [("features/", "Features"), ("guides/", "Guides"), ("compare/", "Compare"), ("faq/", "FAQ")]


def read(path):
    head, body = path.read_text().split("\n---\n", 1)
    meta = dict(line.split(": ", 1) for line in head.splitlines() if ": " in line)
    rel = path.relative_to(web / "pages").with_suffix("")
    slug = "" if str(rel) == "index" else str(rel.parent if rel.name == "index" else rel) + "/"
    return {"slug": slug, "body": body, **meta}


def conditions(text):
    """{{#github}}…{{/github}} shows with a repository, {{^github}}…{{/github}} without one."""
    text = re.sub(r"{{#github}}(.*?){{/github}}", r"\1" if github else "", text, flags=re.S)
    return re.sub(r"{{\^github}}(.*?){{/github}}", "" if github else r"\1", text, flags=re.S)


def picture(m):
    key, alt, extra = (m[1].split("|") + [""])[:3]
    w, h = {"editor": (2480, 1640), "library": (2480, 1640), "recorder": (1720, 1120), "draw": (1720, 360), "setup": (1240, 1120)}[key]
    return (f'<img src="{{{{root}}}}static/{key}.webp" srcset="{{{{root}}}}static/{key}-small.webp 1000w, {{{{root}}}}static/{key}.webp {w}w" '
            f'sizes="(max-width: 1200px) 94vw, 1100px" width="{w}" height="{h}" alt="{html.escape(alt)}" {extra or "loading=lazy"}>')


def graph(page, titles):
    app = {"@type": "SoftwareApplication", "name": name, "applicationCategory": "MultimediaApplication",
           "operatingSystem": "macOS 15 or later", "softwareVersion": version, "isAccessibleForFree": True,
           "license": "https://polyformproject.org/licenses/noncommercial/1.0.0/",
           "description": "Source-available screen recorder and video editor for Mac with auto zoom, drawing, camera and captions.",
           "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}}
    if url:
        app |= {"url": url + "/", "image": url + "/static/icon.png", "screenshot": url + "/static/editor.webp"}
    if github:
        app["sameAs"] = github
    if download_origin:
        app["downloadUrl"] = download_origin + "/downloads/Macri.dmg"
    items = []
    if not page["slug"]:
        site = {"@type": "WebSite", "name": name}
        items = [site | ({"url": url + "/"} if url else {}), app]
        if url:
            items.append({"@type": "VideoObject", "name": "Macri: free screen recorder and video editor for Mac",
                          "description": "Record your Mac screen, zoom in on clicks, draw while you talk, edit and export, in two minutes.",
                          "thumbnailUrl": url + "/static/intro.jpg", "contentUrl": url + "/static/intro.mp4", "inLanguage": "en", "uploadDate": "2026-12-27T00:00:00+06:00", "duration": "PT2M12S"})
    else:
        if page["slug"] == "download/":
            items.append(app)
        if page.get("kind") == "article":
            item = {"@type": "TechArticle", "headline": page["heading"], "description": page["description"],
                    "dateModified": updated, "author": {"@type": "Organization", "name": "Macri contributors"}}
            if url:
                item["image"] = url + "/static/editor.webp"
            items.append(item)
        if url:
            trail, parts = [("", name)], page["slug"].strip("/").split("/")
            trail += [("/".join(parts[: i + 1]) + "/", titles.get("/".join(parts[: i + 1]) + "/", "")) for i in range(len(parts))]
            items.append({"@type": "BreadcrumbList", "itemListElement": [
                {"@type": "ListItem", "position": i + 1, "name": t, "item": f"{url}/{s}"} for i, (s, t) in enumerate(trail)]})
    return json.dumps({"@context": "https://schema.org", "@graph": items}, ensure_ascii=False).replace("</", "<\\/")


def render(page, titles, layout):
    missing = page["slug"] == "404/"
    base = "/" if missing else "../" * page["slug"].count("/") or "./"
    if missing and url:
        base = "/" + url.split("/", 3)[3] + "/" if url.count("/") > 2 else "/"
    download = "{{root}}download/"
    here = f"{url}/{page['slug']}"
    head = [f'<title>{html.escape(page["title"])}</title>', f'<meta name="description" content="{html.escape(page["description"])}">']
    if missing:
        head.append('<meta name="robots" content="noindex">')
    elif url:
        head.append(f'<link rel="canonical" href="{here}">')
    head += [f'<meta property="og:{k}" content="{html.escape(v)}">' for k, v in {
        "type": "article" if page.get("kind") == "article" else "website", "site_name": name, "title": page["title"], "description": page["description"],
        **({"url": here, "image": url + "/static/social.png", "image:width": "1200", "image:height": "630", "image:alt": "Macri, the free screen recorder for Mac"} if url else {})}.items()]
    head.append('<meta name="twitter:card" content="summary_large_image">')
    if verification and not page["slug"]:
        head.append(f'<meta name="google-site-verification" content="{html.escape(verification)}">')
    if not missing:
        head.append(f'<script type="application/ld+json">{graph(page, titles)}</script>')
    links = "".join(f'<a href="{{{{root}}}}{s}"{" aria-current=page" if page["slug"].startswith(s) else ""}>{t}</a>' for s, t in nav)
    body = page["body"]
    if page.get("kind") == "article":
        body = (f'<article class="read"><p class="trail"><a href="{{{{root}}}}guides/">Guides</a></p><h1>{page["heading"]}</h1>'
                f'<p class="lead">{page["lead"]}</p>{body}<p class="stamp">Updated <time datetime="{updated}">27 December 2026</time></p></article>'
                '{{cta}}')
    cta = (web / "cta.html").read_text()
    text = layout.replace("{{head}}", "\n".join(head)).replace("{{nav}}", links).replace("{{body}}", body).replace("{{cta}}", cta)
    text = conditions(text)
    text = re.sub(r"{{#checksum}}(.*?){{/checksum}}", r"\1" if checksum else "", text, flags=re.S)
    text = re.sub(r"{{picture (.*?)}}", picture, text)
    download_dir = "{{root}}downloads/" if archive.exists() else download_origin + "/downloads/"
    file = download_dir + "Macri.dmg"
    for k, v in {"file": file, "download_dir": download_dir, "download": download, "github": github, "version": version, "size": size, "checksum": checksum, "root": base}.items():
        text = text.replace("{{" + k + "}}", v)
    left = re.findall(r"{{.*?}}", text)
    if left:
        sys.exit(f"{page['slug']}: unknown placeholder {left}")
    return text


archive = root / "dist/Macri.dmg"
# GitHub Pages builds without a local DMG use the official site's download.
download_origin = url if archive.exists() else config["url"].rstrip("/")
size = f"{archive.stat().st_size / 1e6:.1f} MB" if archive.exists() else "under 5 MB"
checksum = hashlib.sha256(archive.read_bytes()).hexdigest() if archive.exists() else ""
if not checksum and not download_origin:
    sys.exit("Provide dist/Macri.dmg or configure the download site URL.")
pages = [read(p) for p in sorted((web / "pages").rglob("*.html"))]
titles = {p["slug"]: p.get("name", p["title"]) for p in pages}
for key in ("title", "description"):
    values = [p[key] for p in pages]
    if len(set(values)) != len(values):
        sys.exit(f"Two pages share a {key}")
if out.exists():
    shutil.rmtree(out)
shutil.copytree(web / "static", out / "static")
shutil.copy(web / "static/favicon.ico", out / "favicon.ico")
shutil.copy(web / "style.css", out / "static")
shutil.copy(web / "stage.js", out / "static")
shutil.copy(root / "assets/face.svg", out / "static")
icon = (root / "assets/icon.svg").read_text().replace('viewBox="0 0 1024 1024" width="1024" height="1024"', 'viewBox="100 100 824 824"')
(out / "static/icon.svg").write_text(icon)
css_v = hashlib.sha256((web / "style.css").read_bytes()).hexdigest()[:8]
js_v = hashlib.sha256((web / "stage.js").read_bytes()).hexdigest()[:8]
layout = (web / "layout.html").read_text().replace("static/style.css", f"static/style.css?v={css_v}")
for p in pages:
    missing = p["slug"] == "404/"
    target = out / ("404.html" if missing else p["slug"] + "index.html")
    target.parent.mkdir(parents=True, exist_ok=True)
    rendered = render(p, titles, layout).replace("static/stage.js", f"static/stage.js?v={js_v}")
    target.write_text(rendered)
(out / ".nojekyll").touch()
if archive.exists():
    (out / "downloads").mkdir()
    shutil.copy(archive, out / "downloads")
    (out / "downloads/CHECKSUMS").write_text(f"{checksum}  Macri.dmg\n")
if url:
    listed = "".join(f"<url><loc>{url}/{p['slug']}</loc><lastmod>{updated}</lastmod></url>" for p in pages if p["slug"] != "404/")
    (out / "sitemap.xml").write_text(f'<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">{listed}</urlset>')
    (out / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {url}/sitemap.xml\n")
else:
    print("No site address set: canonical links, sitemap and robots.txt are left out.")
print(f"{len(pages)} pages in {out}")
