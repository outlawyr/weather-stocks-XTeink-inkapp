"""Builds index.lua and lockscreen.lua. Each gets its own copy of src/core.lua."""
from pathlib import Path

here = Path(__file__).resolve().parent
core = (here / 'src/core.lua').read_text(encoding='utf-8')
for source, target in (('app.lua', 'index.lua'), ('lock.lua', 'lockscreen.lua')):
    text = core + (here / 'src' / source).read_text(encoding='utf-8')
    (here / target).write_text(text, encoding='utf-8', newline='\n')
    print('built', target)
