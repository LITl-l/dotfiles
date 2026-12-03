"""設定画面の実装 (例)。仕様の語彙ではなく、実装自身の語彙で書かれている。"""


class SettingsForm:
    def __init__(self, role: str):
        self.role = role  # "admin" | "editor" | "viewer"
        self.status = "editing"  # "editing" | "saving" | "error" | "done" | "denied"
        self.pending = None  # 編集中の操作。未編集なら None
        self.saved = False

    def edit(self, op: str) -> None:
        if self.status == "editing":
            self.pending = op

    def save(self) -> None:
        if self.status == "editing" and self.pending is not None:
            self.status = "saving"

    def receive(self, network_ok: bool) -> None:
        if self.status != "saving":
            return
        if self.role == "viewer":
            self.status = "denied"
        elif network_ok:
            self.status = "done"
            self.saved = True
        else:
            self.status = "error"

    def retry(self) -> None:
        if self.status == "error":
            self.status = "saving"


def save_once(role: str, op: str, network_ok: bool) -> str:
    """1 回だけ保存を試みたあとの状態を返す。"""
    form = SettingsForm(role)
    form.edit(op)
    form.save()
    form.receive(network_ok)
    return form.status
