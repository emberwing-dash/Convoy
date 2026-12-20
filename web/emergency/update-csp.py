#!/usr/bin/env python3
"""Recompute the CSP script hash in index.html after editing its <script>. Run: python3 web/emergency/update-csp.py"""
import base64, hashlib, pathlib, re
p = pathlib.Path(__file__).with_name("index.html"); s = p.read_text()
body = s[s.index("<script>") + 8 : s.index("</script>")]
h = base64.b64encode(hashlib.sha256(body.encode()).digest()).decode()
p.write_text(re.sub(r"script-src 'sha256-[^']+'", f"script-src 'sha256-{h}'", s)); print(h)
