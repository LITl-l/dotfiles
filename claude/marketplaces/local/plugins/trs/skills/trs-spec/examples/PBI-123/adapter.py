"""trs と src/settings.py の間のアダプタ。

語彙の変換だけをする。結果を判断するコード (仕様の decide に当たるもの) は書かない。
書くと、照合は実装ではなくアダプタ自身との比較になる。
"""

import json
import sys

sys.dont_write_bytecode = True  # 例のディレクトリを汚さない
sys.path.insert(0, "src")
from settings import SettingsForm, save_once  # noqa: E402

UI = {"editing": "Editing", "saving": "Saving", "error": "ErrorShown", "done": "Done", "denied": "Denied"}
RESULT = {"done": "Saved", "error": "KeptWithError", "denied": "Rejected"}


def observe(form: SettingsForm) -> dict:
    return {
        "ui": UI[form.status],
        "draft": "Empty" if form.pending is None else "Edited",
        "saved": form.saved,
    }


form = None
for line in sys.stdin:
    msg = json.loads(line)
    try:
        if msg["type"] == "reset":
            form = None
            reply = {}
        elif msg["type"] == "case":
            i = msg["input"]
            status = save_once(i["role"].lower(), i["op"].lower(), i["net"] == "NetOk")
            reply = {"observation": RESULT[status]}
        else:
            action, args = msg["action"], msg["args"]
            if action == "init":
                form = SettingsForm(args["r"].lower())
                op = args["o"].lower()
            elif action == "edit":
                form.edit(op)
            elif action == "save":
                form.save()
            elif action == "respond":
                form.receive(args["n"] == "NetOk")
            elif action == "retry":
                form.retry()
            else:
                raise ValueError(f"unknown action {action!r}")
            reply = {"observation": observe(form)}
    except Exception as e:  # 観測を作文せず、trs にエラーとして返す (終了コード 2)
        reply = {"error": f"{type(e).__name__}: {e}"}
    print(json.dumps(reply), flush=True)
