"""Compile an isolated native panel and check it against a loopback LocalAiMux fixture."""
import gzip
import json
import shutil
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "shared/optimizer"
received = []
catalogs = []
answers = {
    "请简化收货手续": dict(body="请依据复核成本简化收货手续。", refs=[
        dict(id="M5",quote="依据复核成本",why="避免节省登记时间却增加复核工作。"),
        dict(id="M1",quote="错误引用",why="应被丢弃")]),
    "你好": "你好", "  请整理\n值班表  ": "请按交班时间整理值班表。",
    "请照录整段原话。": dict(keep=True), "你好，帮我写邀请函。": dict(body="请起草邀请函。"),
    "请保留原稿，分析语气。": "保留原稿，分析语气。", "帮我弄一下": dict(question="要交付什么？"),
    "空回复": "", "未授权": "", "限流": "", "跳转": "", "断开": "",
    "延迟取消": "过期文本", "延迟修改": "过期文本",
    "综合测试":dict(body="请对照原始依据核实交货统计，把复核和返工也算入成本。",refs=[
        dict(id="M5",quote="把复核和返工也算入成本",why="避免低估成本"),
        dict(id="M6",quote="对照原始依据核实交货统计",why="核实统计条件")]),
    "隐藏中完成":"请按相同口径核实交货时间。",
}


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        assert self.path == "/v1/models"
        assert self.headers["Authorization"] == "Bearer lmx_fixture"
        catalogs.append(self.path)
        data = json.dumps({"data":[{"id":"codebuddy/hy4.1-flash"},{"id":"example/second"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        assert self.path == "/v1/chat/completions"
        assert self.headers["Authorization"] == "Bearer lmx_fixture"
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert set(body) == {"model", "stream", "messages"}
        assert body["stream"] is False
        system, user = body["messages"]
        assert system["role"] == "system" and user["role"] == "user"
        assert system["content"].startswith((ASSETS / "online.txt").read_text())
        assert "https://" not in system["content"] and "Translate the JSON" not in system["content"]
        material = json.loads(user["content"])
        raw = material["text"]
        combined = raw in ("综合测试","隐藏中完成")
        assert body["model"] == ("codebuddy/hy4.1-flash" if combined else "codebuddy/hy4flash-free")
        for m in json.loads((ASSETS / "methods.json").read_text()):
            assert (m["action"] in system["content"]) == (not combined or m["id"] in ("M5","M6"))
        if combined:
            assert len(material["knowledge"]) == 2 and "交货统计包含返工时间" in material["knowledge"]
            assert "分母" in material["knowledge"][0] and "dispatch.md" not in user["content"]
        else:
            assert set(material) == {"text"}
        received.append(raw)
        if raw == "断开":
            self.close_connection = True
            return
        if combined:
            time.sleep(1.3)
        if raw.startswith("延迟"):
            time.sleep(.6)
        answer = answers[raw]
        if isinstance(answer, dict):
            answer = json.dumps(answer, ensure_ascii=False)
        data = json.dumps({"choices":[{"message":{"content":answer}}]}).encode()
        self.send_response({"未授权":401,"限流":429,"跳转":307}.get(raw,200))
        if raw == "跳转":
            self.send_header("Location","/unexpected")
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    def log_message(self,*args):
        pass


with tempfile.TemporaryDirectory() as temp, ThreadingHTTPServer(("127.0.0.1",0),Fixture) as server:
    folder = Path(temp)
    shutil.copytree(ASSETS, folder/"optimizer")
    shutil.copy(ROOT/"mac/Resources/AppIcon.png",folder/"AppIcon.png")
    with gzip.open(ROOT/"mac/Resources/dictionary.sqlite3.gz") as source, (folder/"dictionary.sqlite3").open("wb") as dest:
        shutil.copyfileobj(source,dest)
    src = ROOT/"mac/Sources"
    (folder/"Panel.swift").write_text((src/"Panel.swift").read_text()+"\n"+(ROOT/"mac/Tests/PromptPanel.swift").read_text())
    subprocess.run(["xcrun","swiftc",*[p for p in src.glob("*.swift") if p.name not in ("main.swift","Panel.swift")],
                    "Panel.swift","-o","PromptChecks"],cwd=temp,check=True)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        subprocess.run(["./PromptChecks",f"http://127.0.0.1:{server.server_port}",ROOT/"mac/Tests/mock-agent.py"],cwd=temp,check=True,timeout=45)
        assert received == list(answers), received
        assert catalogs == ["/v1/models"]*2
        print(len(received),"single submissions verified")
    finally:
        server.shutdown()
        out = ROOT/"mac/.build"
        out.mkdir(exist_ok=True)
        for file in folder.glob("*.png"):
            shutil.copy(file,out/file.name)
