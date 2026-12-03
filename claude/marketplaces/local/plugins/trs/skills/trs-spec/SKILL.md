---
name: trs-spec
description: >-
  人が要件と振る舞いを所有し、AI はそれを基に実装する開発を、TRS (テスト要求仕様) で回すスキル。
  仕様は Quint で書き (因子の型・AC の事前条件と事後条件・規則・不変条件・witness)、`trs check` で
  未定義の入力・AC の重複・空虚な AC・規則違反・不変条件違反・到達しない witness を検出し、
  `trs conform` で実装 (JSON Lines のアダプタ越し) を仕様と照合する。照合は全入力とモデルから生成した
  トレースで行い、期待値はアダプタに渡らない。
  Use when the user mentions TRS / テスト要求仕様, 受け入れ基準 (AC), 仕様駆動開発 (spec-driven development),
  Quint, model-based testing, 決定表, 因子水準, Gherkin/BDD の代替, 実装と仕様の照合, or says things like
  「AI に実装させると認識とズレる」「仕様を AI に書き換えられたくない」「テストが実装に合わせて作られている」
  「未定義の振る舞いを洗い出したい」.
---

# TRS: 人が振る舞いを所有し、AI はそれを基に作る

道具は [trs](https://github.com/LITl-l/trs) (CLI)。このスキルは、AI が人と仕様を書き、仕様を基に実装するときの作法だけを持つ。名前の規約・オプション・アダプタのプロトコルは trs の README が正で、ここでは繰り返さない。

## なぜこの形か

| ズレの原因 | 機構 |
| --- | --- |
| 仕様が肥大して人が把握しきれない | AC は「事前条件 → 結果」の 1 行。値は因子の型に一元化。`trs matrix` で何が何を参照しているかを 1 枚で見る |
| 未定義の部分を AI がもっともらしく埋める | `trs check` が、どの AC も当たらない入力 (`gap`) を具体的な値で出す。埋めるかどうかは人が決める |
| 期待値が実装から作られる | 期待値は仕様 (`decide`、状態の遷移) から trs が計算する。アダプタには入力と操作しか渡らず、サンドボックスの中から仕様も見えない |
| AI が仕様を実装に合わせて書き換える | 仕様は CODEOWNERS で人の承認必須。trs は flake.lock で固定し、作業ツリーの外に置く |
| テストが通っても何も検証していない | 比較は trs の中の 1 か所だけ。witness で到達可能性を要求し、同じことを 2 回尋ねて非決定性を検出する。実装はミューテーションテストで「壊して落ちるか」を確かめる |

原則: **オラクル (何が正しいか) は人が持ち、入力生成と比較は機械が持つ。** LLM は仕様の下書きと実装を手伝うが、判定には使わない。

## こういうときは使わない

- 小さな変更・バグ修正・既存の振る舞いを変えない作業。仕様化の費用が回収できない
- 新規プロジェクトの立ち上げ。所有すべき振る舞いがまだ無い
- 既存機能の一括変換。TRS は PBI 単位で、全入力を列挙できる大きさに限る。価値の高い UC を 1 つ選ぶ
- 根拠となる一次資料 (仕様書・デザイン) が手元に無い。仕様化より先に資料の所在を確認する

## 3 つの層

1. **仕様 (人が所有):** `specs/<PBI>/<Module>.qnt`。因子と結果の型、AC の `pre` / `post`、`@rule`、`Inv_*`、`Witness_*`
2. **設計の検査:** `trs check` (gap・overlap・vacuous・rule・invariant・witness)、`trs matrix` (参照の表と警告)
3. **実装の適合:** `trs conform` — 状態を持たない振る舞いは `ALL_INPUTS` の全入力を、状態を持つ流れは `quint run --mbt` のトレースを、アダプタ越しに実装で再生して比べる。不一致は縮めて ITF で保存し、`trs replay` で再生する

## 構成

```
examples/PBI-123/       完成例: 仕様・実装・アダプタ。check が 0 件、conform が通り、実装を壊すと落ちることを確かめてある
templates/
  Spec.qnt              仕様の雛形 (trs check が 0 件、conform が通ることを確かめてある)
  flake.nix             trs を flake input として固定する
  CODEOWNERS            仕様と固定の変更に人の承認を必須にする
  claude-settings.json  編集ツールから specs/ を外す
references/
  authoring.md      仕様の作成を手伝うときの進め方
  implementation.md 仕様を基に実装し、アダプタを書いて照合するときの進め方
  operations.md     導入・CI・固定・仕様変更の流れ
```

## モードを判断する

| 依頼 | 読むもの |
| --- | --- |
| 仕様書・デザイン・PBI から仕様を作る / AC を整理する / 未定義を洗い出す | `authoring.md`、`examples/PBI-123/specs/` |
| 仕様を基に機能を作る / アダプタを書く / 照合が落ちた | `implementation.md`、`examples/PBI-123/adapter.py` |
| リポジトリに導入する / CI に組み込む / 運用設計 | `operations.md` |
| 既存の仕様をレビューしてほしい | `trs check` と `trs matrix` を実行し、機械の指摘と「人が確認すべきこと」を分けて報告する (`authoring.md` の指摘の扱い)。trs は仕様のディレクトリに書き込まないので、他人の `specs/` に対して実行してよい |
| 既存の Gherkin / 受け入れ基準を移行したい | `authoring.md` の移行の節 |

## 実行

```bash
nix run github:LITl-l/trs -- check  specs/PBI-123/Settings.qnt
nix run github:LITl-l/trs -- matrix specs/PBI-123/Settings.qnt
nix run github:LITl-l/trs -- conform specs/PBI-123/Settings.qnt --adapter "python3 adapter.py" --record out/
nix run github:LITl-l/trs -- replay  specs/PBI-123/Settings.qnt out/mismatch-1.itf.json --adapter "python3 adapter.py"
```

導入済みのプロジェクトでは、flake.lock で固定した版を使う: `nix develop -c trs …` (`templates/flake.nix`)。`github:LITl-l/trs` をそのまま使うと、trs の変更が予告なく入る。

終了コード: `0` 指摘なし / `1` 指摘あり (不一致・非決定性を含む) / `2` 仕様・道具・アダプタのエラー。2 は「検査できなかった」で、合格ではない。

## 共通の規則

1. **期待値の根拠は仕様書とデザイン。実装ではない。** 実装を見てよいのは「その入力状態を作れるか」を確かめるときだけ。
2. **未定義は未定義のまま扱う。** `gap` は人への質問のリスト。AI が AC を足して消さない。
3. **3 分類 (正常 / 準正常 / 例外) を全 UC で明示する。** 該当がなければ「なし」と書く。
4. **`specs/**` と `flake.lock` は人の明示的な指示なしに編集しない。** 作成モードで人と一緒に仕様を書くのは可。型・`pre` / `post`・`@rule`・`Inv_*`・`Witness_*` は人が所有し、AI が書いてよいのは action の本体だけ。
5. **検査の合格を意図との一致と取り違えない。** check はモデルの一貫性、conform は観測の一致を示すだけ。

## 報告のしかた

機械で確かめたことと、人が確かめるべきことを分けて書く。**報告には実際に実行したものだけを書く。実行していない検査は「未実行」と明示する (結果を作文しない)。**

- 機械 — 実行したものだけ: `trs check` の指摘 (`gap` は具体的な値つきで)、`trs matrix` の警告、`trs conform` の `seed:`・`sandbox:`・不一致と非決定性の件数、記録した反例のパス
- 人: AC の内容が意図通りか、「なし」の判断、未定義をどう扱うか、不変条件と witness の文が意図通りか
