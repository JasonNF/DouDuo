#!/usr/bin/env python3
"""长视频退出 App 回来播不了 / 等一会儿从头播（老板 11-24）。"""
import re, sys, pathlib, subprocess, tempfile
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
p = (R / "ShortVideoPlayer.swift").read_text()
probe = (R / "DYSwipeProbe.swift").read_text()
fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)

_rb = p.index("    private func rebuild() {")
rb = p[_rb:p.index("\n    private func ", _rb + 1)]
check("let localResume = rebuildResumePosition" in rb and "restorePosition(localResume, using: p)" in rb, "重建时接着原位置（在线也算）")
check("var restoreWithVLC = rebuildResumePosition" in p, "换 VLC 兜底也接着原位置")
check("offlineContext?.inLibrary == true ? pendingOfflineSeek" not in rb, "不再只给离线库带进度")
check("func checkAfterForeground(_ p: AVPlayer)" in p and p.count("checkAfterForeground(p)") >= 2, "回前台检查能不能播")
f = p[p.index("        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)"):][:900]
check("guard offlineContext != nil" not in f and "retryPlayback()" in f, "在线视频中途出错也重试")
check("applicationState == .active else { return }" in f, "后台出错留给回前台处理")
check('"DDLIFE background' in probe and '"DDLIFE foreground' in probe, "前后台切换写日志")

# 把位置规则编出来真跑
a = p.index("    private var rebuildResumePosition: Double? {"); b = p.index("    private func rebuild() {")
body = p[a:b].replace("private var", "var")
harness = """
struct Ctx { var seekTarget: Double? = nil; var offlineInLibrary = false; var pendingOfflineSeek: Double? = nil; var firstFrame = true
  var current: Double = 0; var initialResumePosition: Double? = nil; var duration: Double = 0
  var offlineContext: O? { offlineInLibrary ? O() : nil }
  struct O { var inLibrary = true }
""" + body + """
}
func r(_ c: Ctx) -> Double? { c.rebuildResumePosition }
precondition(r(Ctx(seekTarget: 607, current: 1, duration: 607)) == 607, "重建保留尚未落地的快进目标")
precondition(r(Ctx(current: 448, duration: 607)) == 448, "在线视频播到 448 秒重建 → 448")
precondition(r(Ctx(current: 0.4, duration: 607)) == nil, "刚开头不跳")
precondition(r(Ctx(current: 606.5, duration: 607)) == nil, "快播完不跳到结尾")
precondition(r(Ctx(firstFrame: false, current: 0, initialResumePosition: 120, duration: 607)) == 120, "还没出画面就重建 → 用恢复位置")
precondition(r(Ctx(offlineInLibrary: true, pendingOfflineSeek: 33)) == 33, "离线库照旧")
print("PASS rebuild resume rule")
"""
with tempfile.TemporaryDirectory() as d:
    f2 = pathlib.Path(d) / "R.swift"; f2.write_text(harness)
    out = subprocess.run(["swift", str(f2)], text=True, capture_output=True, timeout=120)
print(out.stdout.strip())
if out.returncode != 0: print(out.stderr[-800:])
check(out.returncode == 0, "重建位置规则真跑")
# Exercise the actual six-second callback without sleeping or depending on a CDN failure.
begin = p.index("    private func watchPendingSeek(")
end = p.index("\n    }", begin) + len("\n    }")
watch = p[begin:end].replace("private func", "func")
source = '''
final class AVPlayer {}
enum DYLiveModel { static func log(_ s: String) {} }
struct Deadline {
    static func now() -> Self { Self() }
    static func + (_ d: Self, _ seconds: Int) -> Self { precondition(seconds == 6); return d }
}
final class DispatchQueue {
    static let main = DispatchQueue()
    var fire: (() -> Void)?
    func asyncAfter(deadline: Deadline, execute: @escaping () -> Void) { fire = execute }
}
struct Page {
    let player: AVPlayer?
    let seekGeneration: Int
    let seekTarget: Double?
    let canControlPlayback = true, seeking = false, vlc: Int? = nil
    var isPlaying = true, userPaused = false
    let id = "seek-test"
    let rebuild: () -> Void
''' + watch + '''
}
let player = AVPlayer()
var calls = 0
let page = Page(player: player, seekGeneration: 2, seekTarget: 48, rebuild: { calls += 1 })
func fire(_ state: Page, _ candidate: AVPlayer, _ generation: Int) {
    state.watchPendingSeek(candidate, generation: generation); DispatchQueue.main.fire!()
}
fire(page, player, 1)
fire(page, AVPlayer(), 2)
var paused = page; paused.userPaused = true; paused.isPlaying = false
fire(paused, player, 2)
fire(Page(player: player, seekGeneration: 2, seekTarget: nil, rebuild: { calls += 1 }), player, 2)
precondition(calls == 0)
fire(page, player, 2)
precondition(calls == 1)
'''
with tempfile.TemporaryDirectory() as directory:
    fixture = pathlib.Path(directory) / "Watch.swift"
    fixture.write_text(source)
    subprocess.run(["swift", str(fixture)], check=True, timeout=180)
sys.exit(1 if fails else 0)
