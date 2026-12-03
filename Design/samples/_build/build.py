#!/usr/bin/env python3
"""生成 C-01 三套视觉方向样张：Design/samples/{a,b,c}/index.html。

三套共用同一套液态玻璃材质、Cyano 色板、菜单、设置窗口和首次引导，
差别只在浮窗的位置、形态、展开收起方式和动效。
每个输出文件自包含，不引用外部资源。改样张请改本脚本后重新运行：

    python3 Design/samples/_build/build.py
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


# ---------------------------------------------------------------- 本项目标志规范（只读）
# 标志规范在主检出目录的 Design/logo/（C 形托架），以它为准，只读。
# 查找顺序：环境变量 CYANO_LOGO_DIR → 本检出的 Design/logo → 向上找含 Design/logo 的目录（worktree 在主检出之下）。
def _logo_dir():
    import os
    env = os.environ.get('CYANO_LOGO_DIR')
    if env and Path(env).is_dir():
        return Path(env)
    for base in [ROOT.parent, *ROOT.parents]:
        cand = base / 'logo' if base.name == 'Design' else base / 'Design' / 'logo'
        if (cand / '03-menubar' / 'menubar-template.svg').is_file():
            return cand
    raise SystemExit('找不到标志规范目录 Design/logo/，请设置 CYANO_LOGO_DIR')


LOGO = _logo_dir()
_mb = (LOGO / '03-menubar' / 'menubar-template.svg').read_text()
# 模板图标：去掉标题，填色改为 currentColor，跟菜单栏明暗走
_mb = re.sub(r'<title[^>]*>.*?</title>', '', _mb)
_mb = re.sub(r' role="img"| aria-labelledby="title"', '', _mb).replace('#000000', 'currentColor')
MB_ICON = re.sub(r'width="18" height="18"', 'width="16" height="16"', _mb)


def _data_uri(path):
    import base64
    return 'data:image/svg+xml;base64,' + base64.b64encode(path.read_bytes()).decode()


APPICON_LIGHT = _data_uri(LOGO / '02-app-icon' / 'AppIcon-light.svg')
APPICON_DARK = _data_uri(LOGO / '02-app-icon' / 'AppIcon-dark.svg')

# ---------------------------------------------------------------- 共用样式
COMMON_CSS = r"""
:root { --font: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif; --mono: ui-monospace, "SF Mono", Menlo, monospace; }
/* 色板：取自本项目 Design/logo/README.md 第 2 节，见页尾"规格" */
:root[data-theme="light"] {
  --accent: #2D5350; --accent-soft: rgba(45,83,80,.12);
  --ink: #303638; --ink2: #687277; --ink3: #9AA2A6;
  --page: #F3F4F4; --card: #FFFFFF; --sep: rgba(48,54,56,.10); --ctl: rgba(48,54,56,.06); --ctl2: rgba(48,54,56,.12);
  --glass: rgba(255,255,255,.60); --glass-hi: rgba(255,255,255,.95); --glass-edge: rgba(0,0,0,.10);
  --glass-shadow: 0 10px 30px rgba(20,30,32,.16), 0 1px 3px rgba(20,30,32,.08);
  --win: #F7F8F8; --side: rgba(232,235,236,.78); --group: #FFFFFF; --group-edge: rgba(0,0,0,.06);
  --wall: linear-gradient(160deg, #E3E8E9 0%, #F3F4F4 45%, #D9E0E1 100%);
  --doc: rgba(255,255,255,.88); --line: rgba(48,54,56,.10);
  --btn: #303638; --btn-fg: #FFFFFF;
}
:root[data-theme="dark"] {
  --accent: #87B5AF; --accent-soft: rgba(135,181,175,.16);
  --ink: #E8ECEC; --ink2: #A3ABAE; --ink3: #788084;
  --page: #1E2324; --card: #262C2D; --sep: rgba(232,236,236,.10); --ctl: rgba(232,236,236,.08); --ctl2: rgba(232,236,236,.15);
  --glass: rgba(38,44,46,.56); --glass-hi: rgba(255,255,255,.14); --glass-edge: rgba(0,0,0,.5);
  --glass-shadow: 0 12px 34px rgba(0,0,0,.5), 0 1px 3px rgba(0,0,0,.3);
  --win: #22282A; --side: rgba(46,52,54,.72); --group: #2B3133; --group-edge: rgba(255,255,255,.06);
  --wall: linear-gradient(160deg, #2A3133 0%, #1C2122 50%, #141718 100%);
  --doc: rgba(40,46,48,.88); --line: rgba(232,236,236,.09);
  --btn: #E8ECEC; --btn-fg: #1E2324;
}
/* 花哨壁纸：检验玻璃在高饱和背景上的可读性 */
:root[data-wall="busy"] { --wall: radial-gradient(55% 75% at 12% 18%, #ff6b35 0, transparent 62%), radial-gradient(50% 70% at 88% 22%, #3a5bff 0, transparent 60%), radial-gradient(60% 70% at 55% 105%, #ffd23f 0, transparent 60%), radial-gradient(35% 45% at 42% 48%, #e83e8c 0, transparent 70%), linear-gradient(135deg, #0f8b8d, #5f0f40); }

* { box-sizing: border-box; }
html, body { margin: 0; }
body { background: var(--page); color: var(--ink); font: 14px/1.5 var(--font); -webkit-font-smoothing: antialiased; }
.wrap { max-width: 1240px; margin: 0 auto; padding: 32px 24px 64px; }
.embed .wrap { padding: 0; max-width: none; }
.embed .page-head, .embed section > h2, .embed section > .sec-note { display: none; }
.embed section { margin: 0; }
.page-head { display: flex; gap: 24px; justify-content: space-between; align-items: flex-start; margin-bottom: 28px; }
.page-head h1 { font-size: 26px; margin: 0 0 6px; letter-spacing: -.01em; }
.page-head .pos { font-size: 15px; margin: 0 0 10px; }
.page-head .why { color: var(--ink2); max-width: 780px; margin: 0; }
.toggles { display: flex; flex-direction: column; gap: 8px; align-items: flex-end; flex: none; }
.seg { display: inline-flex; gap: 2px; padding: 3px; border-radius: 10px; background: var(--ctl); }
.seg button { border: 0; background: transparent; color: var(--ink2); font: 13px var(--font); padding: 5px 12px; border-radius: 7px; cursor: pointer; white-space: nowrap; }
.seg button[aria-pressed="true"] { background: var(--card); color: var(--ink); box-shadow: 0 1px 2px rgba(0,0,0,.14); }
section { margin-top: 40px; }
section > h2 { font-size: 18px; margin: 0 0 4px; }
.sec-note { color: var(--ink2); margin: 0 0 16px; font-size: 13px; }

/* 状态卡片 */
.tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(540px, 1fr)); gap: 18px; }
.embed .tiles { grid-template-columns: 1fr; gap: 14px; }
.tile { border-radius: 14px; overflow: hidden; background: var(--card); border: 1px solid var(--sep); }
.desk { position: relative; height: 172px; background: var(--wall); overflow: hidden; }
.tile.demo .desk { height: 200px; }
.tile.big .desk { height: 260px; }
.cap { height: 60px; padding: 9px 14px; overflow: hidden; }
.cap b { font-size: 13px; font-weight: 600; }
.cap b em { font: 500 12px var(--mono); font-style: normal; color: var(--ink3); margin-right: 6px; }
.cap p { margin: 2px 0 0; font-size: 12px; color: var(--ink2); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
/* 桌面道具 */
.docwin { position: absolute; border-radius: 12px; background: var(--doc); box-shadow: 0 6px 18px rgba(0,0,0,.10); padding: 26px 18px 0; }
.docwin::before { content: ""; position: absolute; left: 12px; top: 10px; width: 34px; height: 8px; background: radial-gradient(circle at 4px 4px, #ff5f57 3.5px, transparent 4px), radial-gradient(circle at 17px 4px, #febc2e 3.5px, transparent 4px), radial-gradient(circle at 30px 4px, #28c840 3.5px, transparent 4px); }
.docwin i { display: block; height: 7px; border-radius: 4px; background: var(--line); margin: 0 0 9px; }
.docwin i:nth-child(2) { width: 80%; } .docwin i:nth-child(3) { width: 62%; }
.dock { position: absolute; left: 50%; bottom: 6px; translate: -50% 0; width: 46%; height: 18px; border-radius: 9px; }
.mbar { position: absolute; inset: 0 0 auto 0; height: 22px; }
.notch { position: absolute; left: 50%; top: 0; translate: -50% 0; width: 150px; height: 22px; background: #000; border-radius: 0 0 10px 10px; }
.screen { position: absolute; left: 50%; top: 0; width: 1470px; height: 956px; transform-origin: 0 0; background: var(--wall); }
.screen-label { position: absolute; right: 10px; bottom: 8px; font: 11px var(--mono); color: var(--ink2); background: var(--glass); padding: 2px 8px; border-radius: 6px; backdrop-filter: blur(10px); -webkit-backdrop-filter: blur(10px); }

/* 玻璃材质 */
.glass { background: var(--glass); backdrop-filter: blur(30px) saturate(1.8); -webkit-backdrop-filter: blur(30px) saturate(1.8); box-shadow: var(--glass-shadow), inset 0 0 0 .5px var(--glass-edge), inset 0 1px 0 var(--glass-hi); }

/* 浮窗通用 */
.A.live.stream, .B.live.stream, .C.live.stream .card { transition-duration: 70ms; }
.hud { position: absolute; color: var(--ink); font: 13px/1.4 var(--font); white-space: nowrap; }
.hud .g { flex: none; width: 22px; height: 22px; display: grid; place-items: center; color: var(--ink2); }
.hud .b { min-width: 0; }
.hud .x { flex: none; display: flex; gap: 6px; align-items: center; }
.pv { font-size: 17px; line-height: 23px; color: var(--ink); }
.st { font-size: 13px; font-weight: 500; color: var(--ink); }
.st2 { font-size: 13px; color: var(--ink2); }
.fresh { animation: fresh 140ms ease-out; }
@keyframes fresh { from { opacity: .25; } }
.xfade { animation: xfade 180ms ease-out both; }
@keyframes xfade { from { opacity: 0; filter: blur(3px); } }
.clip2 { max-height: 46px; overflow: hidden; display: flex; flex-direction: column; justify-content: flex-end; white-space: normal; }
.clip2.over { -webkit-mask-image: linear-gradient(to bottom, transparent 0, #000 14px); mask-image: linear-gradient(to bottom, transparent 0, #000 14px); }
.tickr { display: flex; justify-content: flex-end; overflow: hidden; -webkit-mask-image: linear-gradient(90deg, transparent 0, #000 44px); mask-image: linear-gradient(90deg, transparent 0, #000 44px); }
.shimmer { background: linear-gradient(100deg, var(--ink2) 0%, var(--ink2) 38%, var(--accent) 50%, var(--ink2) 62%, var(--ink2) 100%); background-size: 260% 100%; -webkit-background-clip: text; background-clip: text; color: transparent; animation: shim 1.4s linear infinite; }
@keyframes shim { from { background-position: 130% 0; } to { background-position: -30% 0; } }
.kbtn { border: 0; font: 500 13px/1 var(--font); padding: 7px 12px; border-radius: 999px; background: var(--btn); color: var(--btn-fg); cursor: pointer; display: inline-flex; gap: 5px; align-items: center; }
.kbtn.ghost { background: var(--ctl2); color: var(--ink); }
.kbtn.icon { padding: 6px; background: var(--ctl2); color: var(--ink2); }
/* 声波：青绿只用在这里 */
.bars { display: flex; gap: 2.5px; align-items: center; height: 16px; }
.bars i { width: 3px; height: 16px; border-radius: 2px; background: var(--accent); transform: scaleY(.3); animation: bar .9s ease-in-out infinite alternate; }
.bars i:nth-child(1) { animation-duration: .62s; } .bars i:nth-child(2) { animation-duration: .81s; animation-delay: -.3s; } .bars i:nth-child(3) { animation-duration: .55s; animation-delay: -.1s; } .bars i:nth-child(4) { animation-duration: .74s; animation-delay: -.45s; }
@keyframes bar { 0% { transform: scaleY(.22); } 100% { transform: scaleY(1); } }
.bars.quiet i { animation: barq 1.8s ease-in-out infinite; }
.bars.quiet i:nth-child(2) { animation-delay: .15s; } .bars.quiet i:nth-child(3) { animation-delay: .3s; } .bars.quiet i:nth-child(4) { animation-delay: .45s; }
@keyframes barq { 0%, 100% { transform: scaleY(.16); } 50% { transform: scaleY(.34); } }
/* 加载：灰色声波从左到右依次亮起，表示"在录，但还不能识别" */
.bars.load i { background: var(--ink3); transform: scaleY(.45); animation: barl 1.2s ease-in-out infinite; }
.bars.load i:nth-child(2) { animation-delay: .15s; } .bars.load i:nth-child(3) { animation-delay: .3s; } .bars.load i:nth-child(4) { animation-delay: .45s; }
@keyframes barl { 0%, 100% { opacity: .35; } 40% { opacity: 1; } }
.arc { animation: spin .8s linear infinite; }
@keyframes spin { to { transform: rotate(360deg); } }
.pop { animation: pop .3s cubic-bezier(.2,1.4,.4,1); }
@keyframes pop { from { transform: scale(.5); opacity: 0; } }

/* 菜单栏 */
.mb-stage { position: relative; height: 470px; border-radius: 14px; overflow: hidden; background: var(--wall); border: 1px solid var(--sep); }
.menubar { position: absolute; inset: 0 0 auto 0; height: 28px; display: flex; align-items: center; justify-content: space-between; padding: 0 12px; font-size: 13px; color: var(--ink); background: var(--glass); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px); }
.menubar .left { display: flex; gap: 16px; } .menubar .left b { font-weight: 600; }
.menubar .right { display: flex; gap: 6px; align-items: center; }
.menubar .notch { height: 28px; width: 170px; }
.mbi { height: 22px; min-width: 28px; padding: 0 6px; border-radius: 6px; display: flex; gap: 4px; align-items: center; justify-content: center; font: 12px var(--mono); }
.mbi.on { background: var(--ctl2); }
.menu { position: absolute; top: 32px; right: 10px; width: 280px; padding: 5px; border-radius: 12px; color: var(--ink); font-size: 13px; }
.mi { height: 24px; padding: 0 10px 0 24px; border-radius: 7px; display: flex; align-items: center; justify-content: space-between; position: relative; white-space: nowrap; }
.mi .sc { color: var(--ink3); font-size: 12.5px; }
.mi.hl { background: var(--accent); color: #fff; } .mi.hl .sc { color: rgba(255,255,255,.8); }
:root[data-theme="dark"] .mi.hl { color: #1E2324; } :root[data-theme="dark"] .mi.hl .sc { color: rgba(30,35,36,.7); }
.mi .chk { position: absolute; left: 8px; font-size: 12px; }
.mi.dim { color: var(--ink3); }
.mh { height: 22px; padding: 0 10px; display: flex; align-items: flex-end; font-size: 11px; font-weight: 600; color: var(--ink3); }
.mi.status { padding-left: 10px; color: var(--ink2); font-size: 12px; }
.msep { height: 1px; background: var(--sep); margin: 5px 10px; }
.icon-states { display: flex; gap: 22px; position: absolute; left: 22px; bottom: 22px; }
.icon-state { display: flex; flex-direction: column; align-items: center; gap: 6px; font-size: 12px; color: var(--ink2); }
.embed .icon-state, .icon-state { text-shadow: none; }
.icon-state .mbbox { height: 28px; padding: 0 10px; display: flex; gap: 4px; align-items: center; border-radius: 8px; color: var(--ink); font: 12px var(--mono); }
.icon-state span.lab { background: var(--glass); padding: 0 6px; border-radius: 5px; }
.recpill { display: flex; align-items: center; height: 18px; padding: 0 6px; border-radius: 9px; background: var(--ink); color: var(--page); }
.recpill .bars { height: 10px; } .recpill .bars i { width: 2px; height: 10px; background: var(--page); }

/* 窗口通用 */
.stage { padding: 28px; border-radius: 14px; background: var(--wall); border: 1px solid var(--sep); display: flex; flex-wrap: wrap; gap: 20px; justify-content: center; align-items: flex-start; }
.embed .stage { border-radius: 0; border: 0; padding: 20px; }
.window { background: var(--win); border-radius: 22px; box-shadow: 0 22px 60px rgba(0,0,0,.25), 0 0 0 .5px var(--glass-edge); overflow: hidden; color: var(--ink); font-size: 13px; }
.lights { display: flex; gap: 8px; } .lights i { width: 12px; height: 12px; border-radius: 50%; background: #ff5f57; } .lights i:nth-child(2) { background: #febc2e; } .lights i:nth-child(3) { background: #28c840; }

/* 设置 */
.settings { width: 720px; display: flex; padding: 8px; }
.side { width: 196px; flex: none; border-radius: 16px; background: var(--side); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px); padding: 12px 10px; box-shadow: inset 0 0 0 .5px var(--group-edge); }
.side .search { margin: 14px 0 10px; height: 28px; border-radius: 8px; background: var(--ctl); color: var(--ink3); padding: 0 10px; display: flex; align-items: center; gap: 6px; font-size: 12.5px; }
.nav { display: flex; flex-direction: column; gap: 2px; }
.nav a { display: flex; gap: 8px; align-items: center; padding: 5px 8px; border-radius: 8px; color: var(--ink); text-decoration: none; }
.nav a.on { background: var(--ctl2); font-weight: 500; }
.nav .ti { width: 22px; height: 22px; border-radius: 6px; display: grid; place-items: center; color: var(--ink2); background: var(--ctl2); flex: none; }
.nav a.on .ti { background: var(--accent); color: #fff; }
.content { flex: 1; padding: 14px 20px 14px 24px; min-width: 0; }
.content h1 { font-size: 17px; margin: 4px 0 14px; font-weight: 600; }
.ghead { font-size: 12px; color: var(--ink2); margin: 14px 4px 6px; font-weight: 500; }
.group { background: var(--group); border-radius: 12px; box-shadow: inset 0 0 0 .5px var(--group-edge), 0 .5px 1px rgba(0,0,0,.04); }
.row { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 9px 14px; min-height: 42px; }
.row + .row { border-top: 1px solid var(--sep); }
.row .lab { min-width: 0; } .row .lab small { display: block; color: var(--ink2); font-size: 11.5px; }
.radio { width: 16px; height: 16px; border-radius: 50%; box-shadow: inset 0 0 0 1px var(--ctl2); background: var(--group); flex: none; display: inline-grid; place-items: center; }
.radio.on { background: var(--accent); box-shadow: none; } .radio.on::after { content: ""; width: 6px; height: 6px; border-radius: 50%; background: #fff; }
.rl { display: flex; gap: 10px; align-items: flex-start; } .rl .radio { margin-top: 2px; }
.okt { font-size: 12px; color: var(--ink2); white-space: nowrap; display: inline-flex; gap: 4px; align-items: center; }
.okt svg { color: var(--accent); }
.btn { font: 13px var(--font); padding: 4px 12px; border-radius: 999px; border: 0; background: var(--ctl2); color: var(--ink); white-space: nowrap; }
.btn.primary { background: var(--accent); color: #fff; }
:root[data-theme="dark"] .btn.primary { color: #1E2324; }
.btn.lg { padding: 6px 18px; } .btn.disabled { opacity: .4; }
.sg { display: inline-flex; padding: 2px; border-radius: 8px; background: var(--ctl); }
.sg span { padding: 3px 10px; border-radius: 6px; font-size: 12.5px; color: var(--ink2); white-space: nowrap; }
.sg span.on { background: var(--group); color: var(--ink); box-shadow: 0 1px 2px rgba(0,0,0,.15); }
.popup { display: inline-flex; gap: 8px; align-items: center; padding: 3px 6px 3px 10px; border-radius: 7px; background: var(--group); box-shadow: 0 0 0 .5px var(--ctl2), 0 1px 1.5px rgba(0,0,0,.1); white-space: nowrap; }
.popup .chev { color: var(--ink2); font-size: 10px; }
.chip { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 8px; background: var(--ctl); font-weight: 500; white-space: nowrap; }
.chip kbd, .keycap { font: 500 12px/1 var(--font); padding: 4px 7px; border-radius: 6px; background: var(--group); color: var(--ink); box-shadow: 0 .5px 1px rgba(0,0,0,.25); }
.chip .times { color: var(--accent); font-weight: 600; }
.chip.big { font-size: 14px; padding: 6px 12px; }
.hintrow { font-size: 11.5px; color: var(--ink2); padding: 8px 14px 10px; border-top: 1px solid var(--sep); }
.meter { display: flex; gap: 2px; } .meter i { width: 5px; height: 12px; border-radius: 1.5px; background: var(--ctl2); }
.meter i.lv { background: var(--accent); animation: lv 1.1s steps(1) infinite; }
@keyframes lv { 30% { opacity: .25; } 60% { opacity: 1; } }
.fine { color: var(--ink3); font-size: 11.5px; margin: 10px 4px 0; }
.acard .fine { color: var(--ink2); }
.aside { width: 250px; display: flex; flex-direction: column; gap: 12px; }
.acard { border-radius: 14px; padding: 12px; color: var(--ink); font-size: 12.5px; }
.acard h4 { margin: 0 0 8px; font-size: 12px; color: var(--ink2); font-weight: 600; }
.acard .row { padding: 7px 10px; min-height: 34px; }
.pmenu { padding: 5px; border-radius: 10px; }
.pmenu .mi { height: 22px; font-size: 12.5px; }

/* 首次引导 */
.onboard { width: 560px; padding: 18px 22px 22px; }
.ob-head { text-align: center; padding: 18px 20px 18px; }
.appicon { width: 64px; height: 64px; border-radius: 15px; margin: 0 auto 14px; overflow: hidden; box-shadow: 0 6px 16px rgba(0,0,0,.12), inset 0 0 0 .5px rgba(0,0,0,.08); }
.appicon img { width: 100%; height: 100%; display: block; }
.appicon .dk, :root[data-theme="dark"] .appicon .lt { display: none; }
:root[data-theme="dark"] .appicon .dk { display: block; }
.ob-head h2 { font-size: 20px; margin: 0 0 6px; }
.ob-head p { margin: 0; color: var(--ink2); }
.steps .row { min-height: 60px; }
.step-ic { width: 30px; height: 30px; border-radius: 8px; display: grid; place-items: center; flex: none; background: var(--ctl2); color: var(--ink); }
.stepl { display: flex; gap: 12px; align-items: center; min-width: 0; }
.prog { width: 110px; height: 4px; border-radius: 2px; background: var(--ctl2); overflow: hidden; } .prog i { display: block; height: 100%; width: 48%; background: var(--accent); }
.ob-foot { display: flex; justify-content: space-between; align-items: center; margin-top: 18px; color: var(--ink2); font-size: 12.5px; }
.ob-foot .acts { display: flex; gap: 8px; }

/* 规格 */
.spec { display: grid; grid-template-columns: repeat(auto-fit, minmax(520px, 1fr)); gap: 18px; }
.spec .sbox { background: var(--card); border: 1px solid var(--sep); border-radius: 14px; padding: 14px 16px; }
.spec h3 { margin: 0 0 8px; font-size: 14px; }
.spec table { width: 100%; border-collapse: collapse; font-size: 12.5px; }
.spec th { text-align: left; color: var(--ink2); font-weight: 500; padding: 4px 8px 6px 0; border-bottom: 1px solid var(--sep); }
.spec td { padding: 6px 8px 6px 0; border-bottom: 1px solid var(--sep); vertical-align: top; }
.spec tr:last-child td { border-bottom: 0; }
.spec code { font: 11.5px var(--mono); }
.sw { display: inline-block; width: 12px; height: 12px; border-radius: 3px; vertical-align: -2px; margin-right: 5px; box-shadow: inset 0 0 0 .5px rgba(0,0,0,.2); }
"""

# ---------------------------------------------------------------- 图标
P = {
    'check': '<path d="M4 8.4l2.7 2.7L12 5.6"/>',
    'clip': '<rect x="4" y="3.6" width="8" height="10" rx="1.8"/><path d="M6.3 3.6V3a.8.8 0 0 1 .8-.8h1.8a.8.8 0 0 1 .8.8v.6M6.4 7.5h3.2M6.4 10h2.2"/>',
    'alert': '<circle cx="8" cy="8" r="6"/><path d="M8 5v3.6"/><circle cx="8" cy="10.9" r=".55" fill="currentColor"/>',
    'mic': '<rect x="6" y="2.4" width="4" height="7" rx="2"/><path d="M3.9 7.8a4.1 4.1 0 0 0 8.2 0M8 11.9v1.8"/>',
    'micoff': '<rect x="6" y="2.4" width="4" height="7" rx="2"/><path d="M3.9 7.8a4.1 4.1 0 0 0 8.2 0M8 11.9v1.8M2.8 2.8l10.4 10.4"/>',
    'x': '<path d="M5.2 5.2l5.6 5.6M10.8 5.2l-5.6 5.6"/>',
    'retry': '<path d="M12.4 8.2A4.4 4.4 0 1 1 11 4.9"/><path d="M11.6 2.4v2.8H8.8"/>',
    'wave': '<path d="M3 7v2M5.5 5v6M8 3v10M10.5 5.5v5M13 7v2"/>',
    'notch': '<rect x="1.5" y="4.5" width="13" height="7" rx="3.5"/><path d="M6 8h4"/>',
    'caret': '<path d="M5.5 3h4M5.5 13h4M7.5 3v10"/><circle cx="12" cy="11" r="1.7"/>',
    'wifi': '<path d="M2.5 6.5a8 8 0 0 1 11 0M4.5 8.7a5 5 0 0 1 7 0M6.6 10.8a2 2 0 0 1 2.8 0"/><circle cx="8" cy="12.6" r=".6" fill="currentColor"/>',
    'gear': '<circle cx="8" cy="8" r="2.2"/><path d="M8 2v1.6M8 12.4V14M2 8h1.6M12.4 8H14M3.8 3.8l1.1 1.1M11.1 11.1l1.1 1.1M3.8 12.2l1.1-1.1M11.1 4.9l1.1-1.1"/>',
    'text': '<path d="M3.5 4h9M8 4v8.5M5.5 12.5h5"/>',
    'shield': '<path d="M8 2.2l4.6 1.7v3.6c0 3-2 5.2-4.6 6.2-2.6-1-4.6-3.2-4.6-6.2V3.9z"/>',
    'info': '<circle cx="8" cy="8" r="5.6"/><path d="M8 7.3v3.6"/><circle cx="8" cy="5.2" r=".5" fill="currentColor"/>',
    'hand': '<path d="M5.5 8V4.2a1 1 0 0 1 2 0V7.5M7.5 7V3.2a1 1 0 0 1 2 0V7.3M9.5 7.3V4.3a1 1 0 0 1 2 0v4.9c0 2.5-1.6 4.4-4 4.4-1.6 0-2.6-.8-3.5-2.1L2.7 9.3a1 1 0 0 1 1.6-1.1L5.5 9.6"/>',
    'cube': '<path d="M8 2.3l5 2.8v5.8l-5 2.8-5-2.8V5.1zM3 5.1l5 2.8 5-2.8M8 7.9v5.8"/>',
    'search': '<circle cx="7" cy="7" r="3.8"/><path d="M10 10l3 3"/>',
    'batt': '<rect x="1.8" y="5" width="11" height="6" rx="1.6"/><rect x="3.2" y="6.4" width="6.4" height="3.2" rx=".6" fill="currentColor" stroke="none"/><path d="M14.2 7v2"/>',
    'pointer': '<path d="M4 2.5l8.5 6.2-3.9.6 2.2 4.1-1.6.8-2.2-4.1L4 12.6z" fill="currentColor" stroke="#fff" stroke-width=".8"/>',
}


def ic(name, s=16, w=1.6):
    return (f'<svg width="{s}" height="{s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" '
            f'stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round">{P[name]}</svg>')


# ---------------------------------------------------------------- 共用脚本（浮窗引擎）
COMMON_JS = r"""
const SHORT = '把明天下午三点的评审会改到四点';
const LONG = '把明天下午三点的评审会改到四点，顺便通知设计组和测试组的同事，会议室换成三楼的大会议室，另外把上周的需求文档和这次的改动清单一起发到群里，让大家提前看一下。';
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const bars = (k) => `<div class="bars ${k || ''}"><i></i><i></i><i></i><i></i></div>`;
const arc = `<svg class="arc" width="18" height="18" viewBox="0 0 20 20"><circle cx="10" cy="10" r="7.5" fill="none" stroke="var(--accent)" stroke-width="2.4" stroke-linecap="round" stroke-dasharray="17 50"/></svg>`;
/* 新出的字立刻显示，只做 140ms 的透明度过渡，不拖慢出字 */
const fresh = (t, n = 1) => t.length <= n ? `<span class="fresh">${t}</span>` : `${t.slice(0, -n)}<span class="fresh">${t.slice(-n)}</span>`;
function renderHud(s, o = {}) {
  const r = HUD(s, o);
  return `<div class="hud ${DIR} ${r.cls || ''}">${r.html}</div>`;
}
function fit(root) {
  root.querySelectorAll('.clip2').forEach(c => c.classList.toggle('over', c.firstElementChild && c.firstElementChild.offsetHeight > c.clientHeight + 2));
}

/* ---- 演示引擎：浮窗元素常驻，状态之间量出新尺寸再过渡，内容交叉淡入 ---- */
let demo = null, live = null, cur = '';
const frag = (html) => { const d = document.createElement('div'); d.innerHTML = html; return d.firstElementChild; };
function sizeOf(html) {
  const n = frag(html); n.style.visibility = 'hidden'; demo.appendChild(n);
  const t = n.querySelector(TARGET) || (TARGET === '.never' ? n : null); const r = t ? [t.offsetWidth, t.offsetHeight] : null; n.remove(); return r;
}
const setSize = (t, r) => { if (t && r) { t.style.width = r[0] + 'px'; t.style.height = r[1] + 'px'; } };
const targetOf = (h) => h.querySelector(TARGET) || (TARGET === '.never' ? h : null);
function show(s, o = {}) {
  const html = renderHud(s, o), sz = sizeOf(html), n = frag(html);
  if (!live) {
    live = n; live.classList.add('live', 'enter'); demo.appendChild(live);
    setSize(targetOf(live), sz); cur = s; fit(live); return;
  }
  live.classList.remove('enter');
  if (s === cur) {                       /* 同一状态：只换文字，声波等动画节点不动；宽度 70ms 跟上出字 */
    live.className = n.className + ' live stream';
    const ob = live.querySelector('.b'), nb = n.querySelector('.b');
    if (ob && nb) { ob.className = nb.className; ob.innerHTML = nb.innerHTML; }
    const ot = live.querySelector(TARGET), nt = n.querySelector(TARGET);
    if (ot && nt) ot.classList.toggle('two', nt.classList.contains('two'));
  } else {                               /* 换状态：外形过渡，内容交叉淡入 */
    const oldT = live.querySelector(TARGET);
    const oldR = oldT ? [oldT.offsetWidth, oldT.offsetHeight] : null;
    live.className = n.className + ' live';
    live.innerHTML = n.innerHTML;
    const nt = live.querySelector(TARGET);
    if (nt) {
      if (oldR) { setSize(nt, oldR); nt.offsetWidth; }
      else { nt.classList.add('grow'); getComputedStyle(nt).opacity; nt.classList.remove('grow'); }   /* 强制一次样式计算，再去掉起始态，触发过渡 */
    } else if (oldT) {                   /* 卡片缩回圆点 */
      oldT.classList.add('ghost'); live.appendChild(oldT); setTimeout(() => oldT.remove(), 260);
    }
    live.querySelectorAll(XF).forEach(e => e.classList.add('xfade'));
  }
  setSize(targetOf(live), sz);
  cur = s; fit(live);
}
function hide() { if (!live) return; const l = live; live = null; cur = ''; l.classList.add('leave'); setTimeout(() => l.remove(), 400); }
async function loop() {
  const full = '把明天下午三点的评审会改到四点，顺便通知设计组和测试组的同事，会议室换成三楼的大会议室。';
  for (;;) {
    demo.innerHTML = DESK(''); live = null; cur = ''; await sleep(600);
    for (let p = 10; p <= 100; p += 9) { show('loading', { pct: p }); await sleep(110); }
    show('idle'); await sleep(1300);
    for (let i = 1; i <= full.length; i++) { show('preview', { text: full.slice(0, i) }); await sleep(80); }
    await sleep(450);
    show('processing', { text: full }); await sleep(1700);
    show('done'); await sleep(700);
    hide(); await sleep(1000);
  }
}

const STATES = [
  ['loading', '模型加载中', NOTES.loading],
  ['idle', '聆听中 · 还没说话', NOTES.idle],
  ['preview', '聆听中 · 有预览', NOTES.preview],
  ['long', '聆听中 · 预览很长', NOTES.long],
  ['processing', '处理中', NOTES.processing],
  ['done', '输入完成', NOTES.done],
  ['copied', '已复制到剪贴板', NOTES.copied],
  ['error', '出错可重试', NOTES.error],
  ['mic', '麦克风中断', NOTES.mic]
];
const tile = (desk, num, name, note, cls = '') => `<div class="tile ${cls}"><div class="desk">${desk}</div><div class="cap"><b><em>${num}</em>${name}</b><p>${note}</p></div></div>`;
let tilesHtml = tile('', '演示', '完整一次听写', '加载 → 聆听 → 边说边出预览 → 处理中 → 输入完成 → 收起，循环播放。', 'demo')
  + STATES.map(([id, name, note], i) => tile(DESK(renderHud(id)), String(i + 1).padStart(2, '0'), name, note)).join('')
  + tile(`<div class="screen">${DESK(renderHud('preview', { text: '把明天下午三点的评审会改到四点，顺便通知设计组' }))}</div><span class="screen-label">13 英寸 · 1470×956 点 · 等比缩小</span>`, '10', '在 13 英寸屏幕上的占地', '整屏等比缩小，浮窗与屏幕同比例，用来判断会不会挡事。', 'big')
  + EXTRA_TILES();
document.getElementById('tiles').innerHTML = tilesHtml;
document.querySelector('.tile.demo .desk').id = 'demo';
demo = document.getElementById('demo');
document.querySelectorAll('.screen').forEach(sc => { const d = sc.parentElement; const k = d.clientHeight / 956; sc.style.transform = `scale(${k})`; sc.style.marginLeft = (-1470 * k / 2) + 'px'; });
fit(document);
loop();

/* 外观、壁纸、嵌入模式、高度回报 */
const params = new URLSearchParams(location.search);
const part = params.get('part');
if (part) document.querySelectorAll('[data-part]').forEach(s => { s.hidden = s.dataset.part !== part; });
function sync() {
  const r = document.documentElement;
  document.querySelectorAll('[data-set-theme]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.setTheme === r.dataset.theme)));
  document.querySelectorAll('[data-set-wall]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.setWall === r.dataset.wall)));
}
document.querySelectorAll('[data-set-theme]').forEach(b => b.addEventListener('click', () => { document.documentElement.dataset.theme = b.dataset.setTheme; sync(); }));
document.querySelectorAll('[data-set-wall]').forEach(b => b.addEventListener('click', () => { document.documentElement.dataset.wall = b.dataset.setWall; sync(); }));
window.addEventListener('message', e => {
  const d = e.data || {};
  if (d.theme === 'light' || d.theme === 'dark') document.documentElement.dataset.theme = d.theme;
  if (d.wall === 'plain' || d.wall === 'busy') document.documentElement.dataset.wall = d.wall;
  sync();
});
sync();
function report() { if (parent !== window) parent.postMessage({ cyanoSample: DIR, part, h: Math.ceil(document.querySelector('.wrap').getBoundingClientRect().height) }, '*'); }
new ResizeObserver(report).observe(document.body);
report();
"""

# ---------------------------------------------------------------- 共用页面片段
def menu_section(d):
    return f"""
  <section data-part="menu">
    <h2>菜单栏图标与菜单</h2>
    <p class="sec-note">{d['menu_note']}三套共用同一个系统菜单（NSMenu）和同一个图标，选项平铺在一级，不进二级菜单。</p>
    <div class="mb-stage">
      <div class="menubar">
        <div class="left"><b>访达</b><span>文件</span><span>编辑</span><span>显示</span></div>
        {'<div class="notch"></div>' if d['notch_in_menubar'] else ''}
        <div class="right">
          <span class="mbi on">{d['mb_idle']}</span>
          <span class="mbi">{ic('wifi', 16, 1.5)}</span>
          <span class="mbi">{ic('batt', 18, 1.3)}</span>
          <span style="padding:0 4px">周四 14:32</span>
        </div>
      </div>
      <div class="menu glass">
        <div class="mi status">就绪 · 在本机识别</div>
        <div class="msep"></div>
        <div class="mi">开始听写<span class="sc">右⌘ ×2</span></div>
        <div class="mi">复制上一次结果</div>
        <div class="msep"></div>
        <div class="mh">识别引擎</div>
        <div class="mi"><span class="chk">✓</span>标准 · 千问 1.7B<span class="sc">2.3 GB</span></div>
        <div class="mi dim">轻量 · 千问 0.6B<span class="sc">未下载</span></div>
        <div class="msep"></div>
        <div class="mh">麦克风</div>
        <div class="mi"><span class="chk">✓</span>MacBook Pro 麦克风</div>
        <div class="mi">AirPods Pro</div>
        <div class="msep"></div>
        <div class="mi">设置…<span class="sc">⌘ ,</span></div>
        <div class="mi">退出 Cyano<span class="sc">⌘ Q</span></div>
      </div>
      <div class="icon-states">
        <div class="icon-state"><div class="mbbox glass">{d['mb_idle']}</div><span class="lab">空闲</span></div>
        <div class="icon-state"><div class="mbbox glass">{d['mb_load']}</div><span class="lab">模型加载中</span></div>
        <div class="icon-state"><div class="mbbox glass">{d['mb_rec']}</div><span class="lab">录音中</span></div>
        <div class="icon-state"><div class="mbbox glass">{d['mb_err']}</div><span class="lab">需要处理</span></div>
      </div>
    </div>
  </section>"""


def settings_section():
    nav = [('通用', 'gear', 0), ('识别与输入', 'wave', 1), ('文本处理', 'text', 0), ('权限', 'shield', 0), ('关于', 'info', 0)]
    nav_html = ''.join(f'<a class="{"on" if on else ""}"><span class="ti">{ic(i, 14, 1.7)}</span>{n}</a>' for n, i, on in nav)
    meter = ''.join(f'<i class="{"lv" if k < 9 else ""}" style="animation-delay:{-k * .07:.2f}s"></i>' for k in range(20))
    keys = ['左 ⌘ Command', '右 ⌘ Command', '左 ⌥ Option', '右 ⌥ Option', '左 ⌃ Control', '右 ⌃ Control', '左 ⇧ Shift', '右 ⇧ Shift', 'fn（地球仪键）']
    key_menu = ''.join(f'<div class="mi">{"<span class=chk>✓</span>" if k.startswith("右 ⌘") else ""}{k}</div>' for k in keys)
    return f"""
  <section data-part="settings">
    <h2>设置窗口 · 识别与输入</h2>
    <p class="sec-note">三套共用。系统设置式的侧栏加分组表单；快捷键支持连按修饰键（默认"连按两次右 ⌘"）、组合键、长按三种方式，修饰键区分左右。右边三张小卡是快捷键一块的另外几种样子。</p>
    <div class="stage">
      <div class="window settings">
        <aside class="side">
          <div class="lights"><i></i><i></i><i></i></div>
          <div class="search">{ic('search', 13)}搜索</div>
          <nav class="nav">{nav_html}</nav>
        </aside>
        <main class="content">
          <h1>识别与输入</h1>
          <div class="ghead">识别引擎</div>
          <div class="group">
            <div class="row"><div class="rl"><span class="radio on"></span><div class="lab">标准 · 千问 1.7B（8-bit）<small>准确度最高，约 2.3 GB</small></div></div><span class="okt">{ic('check', 13, 2)}已就绪</span></div>
            <div class="row"><div class="rl"><span class="radio"></span><div class="lab">轻量 · 千问 0.6B（8-bit）<small>更快、更省内存，准确度略低</small></div></div><button class="btn">下载</button></div>
          </div>
          <div class="ghead">快捷键</div>
          <div class="group">
            <div class="row"><div class="lab">开始 / 结束听写</div><span class="chip big"><kbd>右 ⌘</kbd><span class="times">×2</span></span></div>
            <div class="row"><div class="lab">触发方式</div><span class="sg"><span class="on">连按修饰键</span><span>组合键</span><span>长按</span></span></div>
            <div class="row"><div class="lab">按键<small>左右分开识别</small></div><span class="popup">右 ⌘ Command<span class="chev">⌃⌄</span></span></div>
            <div class="row"><div class="lab">次数</div><span class="sg"><span class="on">两次</span><span>三次</span></span></div>
            <div class="hintrow">0.35 秒内连按两次右 ⌘ 开始说话，再连按两次结束；输入完成前按 Esc 取消。单按 ⌘ 和 ⌘ 组合键照常给其他应用。</div>
          </div>
          <div class="ghead">麦克风</div>
          <div class="group">
            <div class="row"><div class="lab">输入设备</div><span class="popup">系统默认（MacBook Pro 麦克风）<span class="chev">⌃⌄</span></span></div>
            <div class="row"><div class="lab">输入电平</div><span class="meter">{meter}</span></div>
          </div>
          <p class="fine">识别全部在这台 Mac 上完成，录音和文字不会上传。</p>
        </main>
      </div>
      <div class="aside">
        <div class="acard glass"><h4>选键：点开"按键"</h4><div class="pmenu">{key_menu}</div></div>
        <div class="acard glass"><h4>触发方式选"组合键"时</h4>
          <div class="group">
            <div class="row"><span>开始 / 结束</span><span class="chip"><kbd>⌥</kbd><kbd>Space</kbd></span></div>
            <div class="row"><span style="color:var(--ink2)">点一下再按新组合</span><button class="btn">录制</button></div>
          </div></div>
        <div class="acard glass"><h4>触发方式选"长按"时</h4>
          <div class="group">
            <div class="row"><span>按住说话</span><span class="chip"><kbd>右 ⌥</kbd><span class="times">按住</span></span></div>
            <div class="row"><span style="color:var(--ink2)">按住超过</span><span class="sg"><span>0.2 秒</span><span class="on">0.3 秒</span><span>0.5 秒</span></span></div>
          </div>
          <p class="fine" style="margin:8px 2px 0">松开即结束；短按不触发，原按键照常可用。</p></div>
      </div>
    </div>
  </section>"""


def onboarding_section():
    return f"""
  <section data-part="onboarding">
    <h2>首次使用 · 权限引导</h2>
    <p class="sec-note">三套共用。一页列出需要的三样东西，每项就地给出状态和按钮；必需项完成前"继续"不可点。</p>
    <div class="stage">
      <div class="window onboard">
        <div class="lights"><i></i><i></i><i></i></div>
        <div class="ob-head">
          <div class="appicon"><img class="lt" src="{APPICON_LIGHT}" alt=""><img class="dk" src="{APPICON_DARK}" alt=""></div>
          <h2>欢迎使用 Cyano 语音输入</h2>
          <p>识别全部在这台 Mac 上完成，声音不会离开设备。</p>
        </div>
        <div class="group steps">
          <div class="row"><div class="stepl"><span class="step-ic">{ic('mic', 16, 1.7)}</span><div class="lab">麦克风<small>用来听你说话</small></div></div><span class="okt">{ic('check', 13, 2)}已允许</span></div>
          <div class="row"><div class="stepl"><span class="step-ic">{ic('hand', 16, 1.5)}</span><div class="lab">辅助功能<small>把文字输入到当前光标处，并识别快捷键</small></div></div><button class="btn primary">打开系统设置</button></div>
          <div class="row"><div class="stepl"><span class="step-ic">{ic('cube', 16, 1.6)}</span><div class="lab">识别模型<small>千问 1.7B · 正在准备 1.1 / 2.3 GB</small></div></div><span class="prog"><i></i></span></div>
        </div>
        <div class="ob-foot">
          <span>准备好后，连按两次 <span class="keycap">右 ⌘</span> 开始说话</span>
          <span class="acts"><button class="btn lg">稍后</button><button class="btn lg primary disabled">继续</button></span>
        </div>
      </div>
    </div>
  </section>"""


COLORS = [
    ('主色（只做点睛）', '#2D5350', '#87B5AF', '本项目 Design/logo/README.md 第 2 节：墨绿 / 浅墨绿'),
    ('正文', '#303638', '#E8ECEC', '同上：标题灰 / 暗色文字'),
    ('次要文字', '#687277', '#A3ABAE', '标签灰；深色版由辅助灰 #788084 提亮（自定，保证深色玻璃上可读）'),
    ('弱化', '#9AA2A6', '#788084', '浅色自定 / 辅助灰'),
    ('底色', '#F3F4F4', '#1E2324', '浅灰底 / 暗底'),
    ('图标麦克风头', '#687277', '#788084', '同上：标签灰 / 辅助灰（只用于图标）'),
]
TYPE = [
    ('预览文字', '17 pt / 行高 23，常规', '要大、要清楚'),
    ('状态文字', '13 pt，中等', '"已输入""识别失败"等'),
    ('辅助说明', '13 pt，常规，次要文字色', '"录音已保留"等'),
    ('按钮', '13 pt，中等，胶囊', '深色底浅字；不用彩色'),
    ('设置与菜单正文', '13 pt', '跟随系统'),
]


def spec_section(d):
    sw = lambda c: '' if c == '—' else f'<span class="sw" style="background:{c}"></span>'
    colors = ''.join(f'<tr><td>{n}</td><td>{sw(l)}<code>{l}</code></td><td>{sw(k)}<code>{k}</code></td><td>{s}</td></tr>' for n, l, k, s in COLORS)
    colors += '<tr><td>玻璃</td><td><code>白 60%</code></td><td><code>#262C2E 56%</code></td><td>模糊 30、饱和 1.8、0.5 描边、顶部高光；SwiftUI 用系统 glassEffect，不手绘</td></tr>'
    types = ''.join(f'<tr><td>{a}</td><td>{b}</td><td>{c}</td></tr>' for a, b, c in TYPE)
    sizes = ''.join(f'<tr><td>{a}</td><td>{b}</td></tr>' for a, b in d['sizes'])
    motion = ''.join(f'<tr><td>{a}</td><td><code>{b}</code></td><td><code>{c}</code></td><td>{e}</td></tr>' for a, b, c, e in d['motion'])
    return f"""
  <section data-part="spec">
    <h2>规格</h2>
    <p class="sec-note">颜色和字号三套共用；尺寸和动效是这一套自己的。实现时直接照用。</p>
    <div class="spec">
      <div class="sbox"><h3>颜色</h3><table><tr><th>用途</th><th>浅色</th><th>深色</th><th>来源</th></tr>{colors}</table></div>
      <div class="sbox"><h3>字号</h3><table><tr><th>用途</th><th>规格</th><th>说明</th></tr>{types}</table>
        <h3 style="margin-top:16px">尺寸与圆角</h3><table>{sizes}</table></div>
      <div class="sbox" style="grid-column:1/-1"><h3>状态衔接动效</h3><table><tr><th>衔接</th><th>时长</th><th>曲线</th><th>做法</th></tr>{motion}</table></div>
    </div>
  </section>"""


PAGE = r"""<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>__TITLE__</title>
<script>
(function () {
  var p = new URLSearchParams(location.search), r = document.documentElement;
  var t = p.get('theme'); if (t !== 'light' && t !== 'dark') t = matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  r.dataset.theme = t; r.dataset.wall = p.get('wall') === 'busy' ? 'busy' : 'plain';
  if (p.get('part')) r.classList.add('embed');
})();
</script>
<style>
__CSS__
</style>
</head>
<body>
<div class="wrap">
  <header class="page-head">
    <div>
      <h1>__H1__</h1>
      <p class="pos"><b>定位：</b>__POS__</p>
      <p class="why">__WHY__</p>
    </div>
    <div class="toggles">
      <div class="seg" role="group" aria-label="外观"><button data-set-theme="light">浅色</button><button data-set-theme="dark">深色</button></div>
      <div class="seg" role="group" aria-label="壁纸"><button data-set-wall="plain">素净壁纸</button><button data-set-wall="busy">花哨壁纸</button></div>
    </div>
  </header>

  <section data-part="hud">
    <h2>浮窗</h2>
    <p class="sec-note">__HUDNOTE__</p>
    <div class="tiles" id="tiles"></div>
  </section>
__SECTIONS__
</div>
<script>
const DIR = '__DIR__';
__DIRJS__
__COMMONJS__
</script>
</body>
</html>
"""

# ================================================================ 三个方向
A = dict(
    key='A', out='a', title='方向 A · 程序坞胶囊',
    h1='方向 A · 程序坞胶囊',
    pos='像系统自带的听写：屏幕底部一颗玻璃胶囊，没字时只有指甲盖大。',
    why='浮窗在程序坞上方居中。还没说话时只是一颗 36 点高的小胶囊，里面四根青绿声波；开口后向两侧展开成一行大字，超过一行长成两行的圆角块，再长只留最后两行、上沿淡出。处理中声波收成旋转的弧、文字转灰并有一道光扫过；完成后弧变对勾、胶囊缩回再淡出。动效气质：稳、轻微回弹，和系统控件一致。',
    hud_note='位置：当前屏幕底部、程序坞上方 12 点居中。不抢焦点，不接收键盘；只有出错时的按钮可以点。',
    menu_note='图标是本项目标志的菜单栏模板图标（C 形托架），随菜单栏明暗着色；录音中反白成实心胶囊，加载中变淡，出错旁边加感叹号。',
    notch_in_menubar=False,
    mb_idle=MB_ICON,
    mb_load=f'<span style="opacity:.4;display:flex">{MB_ICON}</span>',
    mb_rec=f'<span class="recpill">{MB_ICON}</span>',
    mb_err=MB_ICON + '<b style="font:600 11px var(--font);margin-left:-2px">!</b>',
    css=r"""
:root { --t-size: 180ms; --e-size: cubic-bezier(.25,.8,.3,1); }
.hud.A { left: 50%; bottom: 30px; translate: -50% 0; border-radius: 22px; overflow: hidden; }
.A .in { display: flex; align-items: center; gap: 10px; height: 100%; padding: 10.5px 16px 10.5px 12px; }
.A.tiny { border-radius: 18px; } .A.tiny .in { padding: 10px 14px; }
.A.multi .in { align-items: flex-end; padding: 11px 16px 11px 12px; }
.A.multi .b { width: 470px; } .A.multi .g { height: 23px; }
.A .x { margin-left: 4px; }
.A.live { transition: width var(--t-size) var(--e-size), height var(--t-size) var(--e-size), border-radius var(--t-size) var(--e-size); }
.A.enter { animation: aIn 260ms cubic-bezier(.2,.9,.3,1.15) both; }
@keyframes aIn { from { opacity: 0; scale: .7; filter: blur(6px); } }
.A.leave { animation: aOut 200ms cubic-bezier(.4,0,1,1) both; }
@keyframes aOut { to { opacity: 0; scale: .85; filter: blur(4px); } }
.docwin.a { left: 22px; top: 16px; width: 56%; height: 112px; }
.dock.glass { }
.screen .dock { height: 64px; width: 54%; border-radius: 20px; bottom: 8px; }
.screen .hud.A { bottom: 84px; }
.screen .docwin.a { left: 120px; top: 70px; width: 820px; height: 540px; }
""",
    js=r"""
const TARGET = '.never', XF = '.in';
const NOTES = {
  loading: '已在录音；灰色声波依次亮起表示模型还在加载，就绪后自动补送，开头不丢。',
  idle: '只是一颗小胶囊：四根青绿声波轻轻呼吸，没有字、没有计时。',
  preview: '开口后向两侧展开成一行 17 点大字；预览只在这里显示，不输入。',
  long: '超过一行长成两行圆角块，只留最后两行，上沿淡出。',
  processing: '再按一次立刻切换：声波收成旋转的弧，文字转灰、光带扫过；先收约 1 秒尾音。',
  done: '弧变对勾，胶囊缩回小胶囊，停 0.6 秒后淡出。',
  copied: '文字无法直接输入时改为复制，提示用 ⌘V 粘贴。',
  error: '录音保留，点"重试"不用重说；× 丢弃这段录音。不会自动消失。',
  mic: '已录部分保留；可重试，或去菜单换麦克风。'
};
function HUD(s, o) {
  const t = o.text ?? (s === 'long' ? LONG : SHORT);
  const wrap = (cls, g, b, x) => ({ cls, html: `<div class="in glass-in"><div class="g">${g}</div>${b ? `<div class="b">${b}</div>` : ''}${x ? `<div class="x">${x}</div>` : ''}</div>` });
  const many = t.length > 26;
  const txt = (inner) => many ? `<div class="clip2 pv"><div>${inner}</div></div>` : `<span class="pv">${inner}</span>`;
  switch (s) {
    case 'loading': return wrap('glass tiny', bars('load'), `<span class="st2">加载中 ${o.pct ?? 62}%</span>`);
    case 'idle': return wrap('glass tiny', bars('quiet'));
    case 'preview': case 'long': return wrap('glass' + (many ? ' multi' : ''), bars(''), txt(fresh(t)));
    case 'processing': return wrap('glass' + (many ? ' multi' : ''), arc, txt(`<span class="shimmer">${t}</span>`));
    case 'done': return wrap('glass tiny', `<span class="pop" style="color:var(--accent)">${ICON.check}</span>`, '<span class="st">已输入</span>');
    case 'copied': return wrap('glass', ICON.clip, '<span class="st">已复制</span><span class="st2">，按 ⌘V 粘贴</span>');
    case 'error': return wrap('glass', ICON.alert, '<span class="st">识别失败</span><span class="st2"> · 录音已保留</span>', `<button class="kbtn">${ICON.retry}重试</button><button class="kbtn icon">${ICON.x}</button>`);
    case 'mic': return wrap('glass', ICON.micoff, '<span class="st">麦克风断开</span><span class="st2"> · 已保留 0:09</span>', `<button class="kbtn">${ICON.retry}重试</button>`);
  }
}
const DESK = (inner) => `<div class="docwin a"><i></i><i></i><i></i></div><div class="dock glass"></div>${inner}`;
const EXTRA_TILES = () => '';
""",
    sizes=[('小胶囊（无字、加载、完成）', '高 36，圆角 18，宽随内容（无字时约 70）'), ('一行预览', '高 44，圆角 22，宽随文字，最宽 560'),
           ('两行预览', '高 68，圆角 22，宽 560'), ('位置', '程序坞上方 12，屏幕水平居中'), ('声波', '4 根 3×16，间距 2.5，青绿')],
    motion=[('出现（按下快捷键）', '260ms', 'cubic-bezier(.2,.9,.3,1.15)', '从 0.7 倍放大、去模糊、淡入，带一点回弹'),
            ('加载 → 聆听', '180ms', 'cubic-bezier(.25,.8,.3,1)', '灰色声波变青绿并开始呼吸，"加载中"交叉淡出，胶囊收窄'),
            ('无字 → 有字', '180ms', '同上', '胶囊从中心向两侧展开到文字宽度，内容交叉淡入'),
            ('每出一个字', '0ms 出字 + 140ms', 'ease-out', '字立刻上屏，只做 25%→100% 透明度；宽度 180ms 跟上'),
            ('一行 → 两行', '180ms', '同上', '高 44→68，宽定格 560；最早的一行从上沿淡出'),
            ('聆听 → 处理', '180ms', '同上', '声波交叉淡成旋转弧（0.8s 一圈），文字转灰并有光带扫过（1.4s 一次）'),
            ('处理 → 完成', '180ms + 300ms', '同上；对勾 cubic-bezier(.2,1.4,.4,1)', '胶囊收回小胶囊，对勾弹出'),
            ('完成 → 消失', '停 600ms 后 200ms', 'cubic-bezier(.4,0,1,1)', '缩到 0.85 倍、模糊、淡出'),
            ('出错 / 麦克风中断', '180ms', '同"无字 → 有字"', '展开露出按钮；不自动消失，Esc 或点 × 收起')],
)

B = dict(
    key='B', out='b', title='方向 B · 顶部细条',
    h1='方向 B · 顶部细条',
    pos='菜单栏下方正中的一条玻璃，永远只占一行。',
    why='浮窗悬在屏幕顶部正中、菜单栏下方 8 点，是一颗独立的玻璃胶囊，不和摄像头开孔相连。还没说话时只有 30 点高、约 120 点宽；开口后左右对称拉宽成一行 17 点大字，再长也不换行，旧字向左滚走、左沿淡出。底边一根 2 点细线专门表达进度：加载时是灰色进度，处理中是青绿光带来回扫。完成后向上收起。动效气质：干脆、精确，只做水平方向的伸缩。',
    hud_note='位置：屏幕顶部正中、菜单栏下方 8 点，有没有摄像头开孔都一样。不抢焦点，不接收键盘；只有出错时的按钮可以点。',
    menu_note='图标是本项目标志的菜单栏模板图标（C 形托架），随菜单栏明暗着色；录音中反白成实心胶囊，加载中变淡，出错旁边加感叹号。',
    notch_in_menubar=False,
    mb_idle=MB_ICON,
    mb_load=f'<span style="opacity:.4;display:flex">{MB_ICON}</span>',
    mb_rec=f'<span class="recpill">{MB_ICON}</span>',
    mb_err=MB_ICON + '<b style="font:600 11px var(--font);margin-left:-2px">!</b>',
    css=r"""
:root { --t-size: 160ms; --e-size: cubic-bezier(.3,0,.2,1); }
.hud.B { left: 50%; top: 32px; translate: -50% 0; border-radius: 20px; overflow: hidden; transform-origin: 50% 0; }
.B .in { display: flex; align-items: center; justify-content: center; gap: 10px; height: 100%; min-height: 40px; padding: 0 18px 0 14px; }
.B.tiny { border-radius: 15px; }
.B.tiny .in { min-height: 30px; min-width: 120px; padding: 0 16px; }
.B .b.tk { width: 470px; }
.B .rail { position: absolute; left: 14px; right: 14px; bottom: 0; height: 2px; border-radius: 1px; overflow: hidden; }
.B .rail i { position: absolute; top: 0; bottom: 0; left: 0; background: var(--accent); }
.B .rail.load i { background: var(--ink3); transition: width .12s linear; }
.B .rail.busy i { width: 30%; animation: sweep 900ms cubic-bezier(.45,0,.55,1) infinite alternate; }
@keyframes sweep { from { left: 0; } to { left: 70%; } }
.B .rail.full i { width: 100%; }
.B.live { transition: width var(--t-size) var(--e-size), height var(--t-size) var(--e-size); }
.B.enter { animation: bIn 220ms cubic-bezier(.3,0,.2,1) both; }
@keyframes bIn { from { opacity: 0; transform: translateY(-8px) scaleX(.35); } }
.B.leave { animation: bOut 180ms cubic-bezier(.4,0,1,1) both; }
@keyframes bOut { to { opacity: 0; transform: translateY(-6px) scaleX(.35); } }
.mbar.b { background: var(--glass); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px); }
.docwin.b { left: 8%; right: 8%; top: 96px; height: 120px; }
.screen .mbar.b { height: 24px; }
.screen .hud.B { top: 32px; }
.screen .docwin.b { left: 200px; right: 200px; top: 160px; height: 600px; }
""",
    js=r"""
const TARGET = '.never', XF = '.in';
const NOTES = {
  loading: '已在录音；灰色声波加底边灰色进度线表示模型还在加载，就绪后自动补送。',
  idle: '菜单栏下方一颗 30 点高的小胶囊，四根青绿声波轻轻呼吸。',
  preview: '左右对称拉宽成一行 17 点大字；预览只在这里显示，不输入。',
  long: '永远一行：新字从右边进来，旧字往左滚、左沿淡出。',
  processing: '再按一次立刻切换：底边青绿光带来回扫，文字转灰；先收约 1 秒尾音。',
  done: '对勾弹出、底线走满，然后整条向上收起淡出。',
  copied: '文字无法直接输入时改为复制，提示用 ⌘V 粘贴。',
  error: '录音保留，点"重试"不用重说；× 丢弃。不会自动消失。',
  mic: '已录部分保留；可重试，或去菜单换麦克风。'
};
function HUD(s, o) {
  const t = o.text ?? (s === 'long' ? LONG : SHORT);
  const tk = t.length > 26;
  const txt = (inner) => tk ? `<div class="tickr pv"><span>${inner}</span></div>` : `<span class="pv">${inner}</span>`;
  const wrap = (cls, g, b, x, rail) => ({ cls, html: `<div class="in"><div class="g">${g}</div>${b ? `<div class="b${tk && /pv/.test(b) ? ' tk' : ''}">${b}</div>` : ''}${x ? `<div class="x">${x}</div>` : ''}</div>${rail || ''}` });
  switch (s) {
    case 'loading': return wrap('glass tiny', bars('load'), `<span class="st2">${o.pct ?? 62}%</span>`, '', `<div class="rail load"><i style="width:${o.pct ?? 62}%"></i></div>`);
    case 'idle': return wrap('glass tiny', bars('quiet'));
    case 'preview': case 'long': return wrap('glass', bars(''), txt(fresh(t)));
    case 'processing': return wrap('glass', arc, txt(`<span class="dim">${t}</span>`), '', '<div class="rail busy"><i></i></div>');
    case 'done': return wrap('glass tiny', `<span class="pop" style="color:var(--accent)">${ICON.check}</span>`, '<span class="st">已输入</span>', '', '<div class="rail full"><i></i></div>');
    case 'copied': return wrap('glass', ICON.clip, '<span class="st">已复制</span><span class="st2">，按 ⌘V 粘贴</span>');
    case 'error': return wrap('glass', ICON.alert, '<span class="st">识别失败</span><span class="st2"> · 录音已保留</span>', `<button class="kbtn">${ICON.retry}重试</button><button class="kbtn icon">${ICON.x}</button>`);
    case 'mic': return wrap('glass', ICON.micoff, '<span class="st">麦克风断开</span><span class="st2"> · 已保留 0:09</span>', `<button class="kbtn">${ICON.retry}重试</button>`);
  }
}
const DESK = (inner) => `<div class="mbar b"></div><div class="docwin b"><i></i><i></i><i></i></div>${inner}`;
const EXTRA_TILES = () => '';
""",
    sizes=[('无字、加载、完成', '高 30，宽约 120，圆角 15'), ('一行预览', '高 40，宽随文字，最宽 560'),
           ('圆角', '一行时 20（全圆）'), ('位置', '屏幕水平居中，菜单栏下方 8；不与摄像头开孔相连'), ('底边进度线', '2 点高，左右各缩进 14')],
    motion=[('出现（按下快捷键）', '220ms', 'cubic-bezier(.3,0,.2,1)', '从菜单栏下方向两侧拉开（横向 0.35→1）并下移 8'),
            ('加载 → 聆听', '160ms', '同上', '灰色进度线淡出，声波变青绿'),
            ('无字 → 有字', '160ms', '同上', '左右对称拉宽到文字宽度，内容交叉淡入'),
            ('每出一个字', '0ms 出字 + 140ms', 'ease-out', '字立刻上屏只做透明度；宽度 160ms 跟上'),
            ('超出一行', '0ms', '—', '不换行不长高：宽定格 560，旧字直接左移，左沿 44 点淡出'),
            ('聆听 → 处理', '160ms', '同上', '声波换成旋转弧，文字转灰，底边青绿光带来回扫（0.9s 一趟）'),
            ('处理 → 完成', '160ms', '同上', '光带走满，对勾弹出，条收窄'),
            ('完成 → 消失', '停 600ms 后 180ms', 'cubic-bezier(.4,0,1,1)', '向上收起（横向 1→0.35、上移 6、淡出）'),
            ('出错 / 麦克风中断', '160ms', '同"无字 → 有字"', '拉宽露出按钮；不自动消失')],
)

C = dict(
    key='C', out='c', title='方向 C · 光标气泡',
    h1='方向 C · 光标气泡',
    pos='跟着文字光标走的一粒玻璃圆点，视线不用离开正在写的地方。',
    why='浮窗出现在当前文字光标的正下方。还没说话时只有一粒 30 点的玻璃圆点，里面一圈青绿细环随呼吸缩放；开口后从圆点右侧长出一张玻璃卡片，17 点大字，最多两行，新字在底部、旧行上沿淡出。处理中细环变成旋转的弧；完成后卡片先缩回圆点，圆点里出对勾再淡掉。拿不到光标位置时（部分应用不提供）退到鼠标指针右下方。动效气质：有弹性、像从光标里冒出来，最灵动，也最需要调校。',
    hud_note='位置：文字光标正下方 6 点，左缘对齐光标；拿不到光标位置时放在鼠标指针右下方 12 点。不抢焦点，不接收键盘；只有出错时的按钮可以点。',
    menu_note='图标是本项目标志的菜单栏模板图标（C 形托架），随菜单栏明暗着色；录音中反白成实心胶囊，加载中变淡，出错旁边加感叹号。',
    notch_in_menubar=False,
    mb_idle=MB_ICON,
    mb_load=f'<span style="opacity:.4;display:flex">{MB_ICON}</span>',
    mb_rec=f'<span class="recpill">{MB_ICON}</span>',
    mb_err=MB_ICON + '<b style="font:600 11px var(--font);margin-left:-2px">!</b>',
    css=r"""
:root { --t-size: 240ms; --e-size: cubic-bezier(.34,1.3,.64,1); }
.hud.C { left: var(--cx, 104px); top: var(--cy, 62px); display: flex; gap: 6px; align-items: flex-start; transform-origin: 0 0; }
.C .dot { width: 30px; height: 30px; border-radius: 50%; flex: none; display: grid; place-items: center; color: var(--ink2); }
.C .ring { width: 13px; height: 13px; border-radius: 50%; border: 2px solid var(--accent); }
.C .ring.quiet { animation: breathe 2.4s ease-in-out infinite; }
.C .ring.talk { animation: talk .5s ease-in-out infinite alternate; }
.C .ring.load { border-color: var(--ink3); border-style: dashed; animation: spin 2.4s linear infinite; }
@keyframes breathe { 0%, 100% { scale: .8; opacity: .7; } 50% { scale: 1; opacity: 1; } }
@keyframes talk { from { scale: .85; } to { scale: 1.25; border-width: 2.5px; } }
.C .card { flex: none; border-radius: 6px 16px 16px 16px; overflow: hidden; }
.C .card.ghost { position: absolute; left: 36px; top: 0; animation: cardOut 220ms cubic-bezier(.4,0,1,1) both; transform-origin: 0 0; }
@keyframes cardOut { to { opacity: 0; scale: .4; filter: blur(3px); } }
.C .cin { display: flex; align-items: center; gap: 10px; min-height: 36px; height: 100%; padding: 6.5px 12px; }
.C .card.two .cin { align-items: flex-end; }
.C .card.two .b { width: 380px; }
.C.live .card { transform-origin: 0 0; transition: width var(--t-size) var(--e-size), height var(--t-size) var(--e-size), opacity 260ms ease-out, scale 260ms cubic-bezier(.34,1.3,.64,1), filter 260ms ease-out; }
.C .card.grow { opacity: 0; scale: .5; filter: blur(4px); }
.C.enter { animation: cIn 340ms cubic-bezier(.34,1.56,.64,1) both; }
@keyframes cIn { from { opacity: 0; scale: .3; } }
.C.leave { animation: cOut 220ms cubic-bezier(.4,0,1,1) both; }
@keyframes cOut { to { opacity: 0; scale: .4; } }
.paper { position: absolute; left: 22px; right: 22px; top: 14px; bottom: -10px; background: var(--doc); border-radius: 12px; box-shadow: 0 0 0 .5px var(--glass-edge), 0 6px 18px rgba(0,0,0,.08); padding: 16px 22px; }
.paper i { display: block; height: 6px; border-radius: 3px; background: var(--line); margin-bottom: 10px; width: 70%; }
.paper .typed { font-size: 13px; color: var(--ink); display: flex; align-items: center; }
.paper .typed::after { content: ""; width: 1.5px; height: 15px; background: var(--ink); margin-left: 1px; animation: caret 1s steps(1) infinite; }
.paper .typed.nocaret::after { display: none; }
@keyframes caret { 50% { opacity: 0; } }
.ptr { position: absolute; color: #000; filter: drop-shadow(0 1px 1px rgba(0,0,0,.3)); }
.screen .paper { left: 160px; right: 160px; top: 60px; bottom: 60px; padding: 40px 60px; }
.screen .paper .typed { font-size: 15px; }
.screen .hud.C { --cx: 255px; --cy: 116px; }
""",
    js=r"""
const TARGET = '.card', XF = '.cin';
const NOTES = {
  loading: '已在录音；圆点里的虚线环在转表示模型加载中，就绪后自动补送。',
  idle: '只有光标下的一粒玻璃圆点，青绿细环慢慢呼吸。',
  preview: '从圆点右侧长出卡片，17 点大字；预览只在这里显示，不输入。',
  long: '卡片最多两行，新字在底部，旧行从上沿淡出。',
  processing: '再按一次立刻切换：细环变旋转的弧，文字转灰、光带扫过；先收约 1 秒尾音。',
  done: '卡片缩回圆点，圆点里出对勾，随后淡掉。',
  copied: '文字无法直接输入时改为复制，提示用 ⌘V 粘贴。',
  error: '录音保留，点"重试"不用重说；× 丢弃。不会自动消失。',
  mic: '已录部分保留；可重试，或去菜单换麦克风。'
};
function HUD(s, o) {
  const t = o.text ?? (s === 'long' ? LONG : SHORT);
  const two = t.length > 22;
  const card = (b, x, cls = '') => `<div class="card glass ${cls}"><div class="cin"><div class="b">${b}</div>${x ? `<div class="x">${x}</div>` : ''}</div></div>`;
  const dot = (inner) => `<div class="dot glass">${inner}</div>`;
  const txt = (inner) => two ? `<div class="clip2 pv"><div>${inner}</div></div>` : `<span class="pv">${inner}</span>`;
  switch (s) {
    case 'loading': return { html: dot('<div class="ring load"></div>') + card(`<span class="st2">加载中 ${o.pct ?? 62}%</span>`) };
    case 'idle': return { html: dot('<div class="ring quiet"></div>') };
    case 'preview': case 'long': return { html: dot('<div class="ring talk"></div>') + card(txt(fresh(t)), '', two ? 'two' : '') };
    case 'processing': return { html: dot(arc) + card(txt(`<span class="shimmer">${t}</span>`), '', two ? 'two' : '') };
    case 'done': return { html: dot(`<span class="pop" style="color:var(--accent)">${ICON.check}</span>`) };
    case 'copied': return { html: dot(ICON.clip) + card('<span class="st">已复制</span><span class="st2">，按 ⌘V 粘贴</span>') };
    case 'error': return { html: dot(ICON.alert) + card('<span class="st">识别失败</span><span class="st2"> · 录音已保留</span>', `<button class="kbtn">${ICON.retry}重试</button><button class="kbtn icon">${ICON.x}</button>`) };
    case 'mic': return { html: dot(ICON.micoff) + card('<span class="st">麦克风断开</span><span class="st2"> · 已保留 0:09</span>', `<button class="kbtn">${ICON.retry}重试</button>`) };
  }
}
const DESK = (inner) => `<div class="paper"><i></i><div class="typed">会议安排：</div></div>${inner}`;
const EXTRA_TILES = () => tile(`<div class="paper"><i></i><div class="typed nocaret">（这个应用不提供光标位置）</div></div><svg class="ptr" style="left:150px;top:62px" width="18" height="18" viewBox="0 0 16 16">${'__PTR__'}</svg>` + renderHud('preview').replace('class="hud C', 'style="--cx:168px;--cy:80px" class="hud C'), '11', '退路 · 拿不到光标位置', '部分应用不提供光标位置：浮窗改到鼠标指针右下方 12 点，其余一样。');
""",
    sizes=[('圆点', '直径 30，玻璃；里面细环 13、线宽 2'), ('卡片', '高 36（一行）/ 59（两行），宽随文字，最宽 420'),
           ('卡片圆角', '左上 6，其余 16，像从圆点里冒出'), ('位置', '光标下方 6，左缘对齐光标；退路：指针右下 12'), ('圆点与卡片间距', '6')],
    motion=[('出现（按下快捷键）', '340ms', 'cubic-bezier(.34,1.56,.64,1)', '圆点从 0.3 倍弹出，原点在光标处'),
            ('加载 → 聆听', '180ms', 'ease-out', '虚线环停转、变成青绿实线环；"加载中"卡片缩回圆点'),
            ('无字 → 有字', '260ms', 'cubic-bezier(.34,1.3,.64,1)', '卡片从圆点右侧长出（0.5→1、去模糊），原点在左上角'),
            ('每出一个字', '0ms 出字 + 140ms', 'ease-out', '字立刻上屏只做透明度；卡片宽度 240ms 弹性跟上'),
            ('一行 → 两行', '240ms', 'cubic-bezier(.34,1.3,.64,1)', '卡片长高到 59，最早一行从上沿淡出'),
            ('聆听 → 处理', '180ms', 'ease-out', '细环换成旋转弧（0.8s 一圈），文字转灰、光带扫过'),
            ('处理 → 完成', '240ms', 'cubic-bezier(.34,1.3,.64,1)', '卡片缩回圆点并淡出，圆点里对勾弹出'),
            ('完成 → 消失', '停 600ms 后 220ms', 'cubic-bezier(.4,0,1,1)', '圆点缩到 0.4 倍淡出'),
            ('出错 / 麦克风中断', '260ms', '同"无字 → 有字"', '卡片长出并露出按钮；不自动消失')],
)


def build(d):
    icons_js = 'const ICON = {' + ','.join(f"{k}: `{ic(k, 16, 1.7)}`" for k in ('check', 'clip', 'alert', 'micoff', 'retry', 'x')) + '};\n'
    js = icons_js + d['js'].replace("'__PTR__'", repr(P['pointer']))
    sections = menu_section(d) + settings_section() + onboarding_section() + spec_section(d)
    html = (PAGE.replace('__TITLE__', d['title']).replace('__H1__', d['h1']).replace('__POS__', d['pos'])
            .replace('__WHY__', d['why']).replace('__HUDNOTE__', d['hud_note']).replace('__SECTIONS__', sections)
            .replace('__CSS__', COMMON_CSS + d['css']).replace('__DIR__', d['key'])
            .replace('__DIRJS__', js).replace('__COMMONJS__', COMMON_JS))
    out = ROOT / d['out'] / 'index.html'
    out.write_text(html, encoding='utf-8')
    print('写出', out.relative_to(ROOT.parent.parent), len(html), '字节')


if __name__ == '__main__':
    for d in (A, B, C):
        build(d)
