# 例: PBI-123 プロジェクト設定の編集

仕様・実装・アダプタがそろった完成例。trs の README にあるプロトコルの例 (`{"r": "Admin", "o": "Change"}` など) は、この仕様のもの。

| ファイル | 持ち主 | 中身 |
| --- | --- | --- |
| `specs/PBI-123/Settings.qnt` | 人 | 権限 × 操作 × 通信の決定表 (`decide`) と、編集 → 保存 → 応答 → 再試行の流れ。不変条件 2 つと witness 1 つ |
| `src/settings.py` | 実装 | 実装自身の語彙 (`"viewer"`、`"error"`、`pending`) で書いた設定画面 |
| `adapter.py` | AI が書いてよい | 仕様の語彙と実装の語彙の変換だけ。結果を判断するコードは無い |

## 動かす

このディレクトリで:

```bash
trs check   specs/PBI-123/Settings.qnt        # 0 finding(s)
trs matrix  specs/PBI-123/Settings.qnt
trs conform specs/PBI-123/Settings.qnt --adapter "python3 adapter.py" --record out/   # coverage: Witness_RetrySaved n/20 traces, 0 finding(s)
```

`trs matrix` の警告 `state variable op is referenced by no AC, rule, invariant or witness` は、`op` が `decide` の入力を作るためだけの状態変数だから出る。因子 `Op` には `@coverage all` が付いているので、因子の側の警告は出ない。

## 壊して落ちるか

`src/settings.py` の `if self.role == "viewer":` を `if False:` に変えて conform を回すと、終了コード 1 になる:

```
[mismatch] case {"net": "NetOk", "op": "Add", "role": "Viewer"}: oracle "Rejected" != observed "Saved"
[mismatch] t11 step 4 respond{"n": "NetOk"}: model {"draft": "Edited", "saved": false, "ui": "Denied"} != observed {"draft": "Edited", "saved": true, "ui": "Done"} (shrunk from 7 steps)
```

- `case` の行は、全入力を流す状態なしの照合の不一致。
- `t11` の行は、生成したトレースの不一致を 4 ステップ (init → edit → save → respond) まで縮めたもの。

記録した `out/mismatch-1.itf.json` を `trs replay` で再生すると、壊したままなら 1、直すと 0 になる。
