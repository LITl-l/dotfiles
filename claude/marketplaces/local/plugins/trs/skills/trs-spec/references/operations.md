# 導入と長期運用

## リポジトリ構成

```
specs/
  PBI-123/
    Settings.qnt          人が所有する仕様 (唯一の情報源)
adapter/                  実装と trs の間のアダプタ (AI が書いてよい)
flake.nix / flake.lock    trs の固定
.github/workflows/trs.yml
.github/CODEOWNERS
```

trs が仕様のディレクトリに生成物を書くことはない。反例は `--record` で指定した場所 (CI では artifact) に出る。

## 導入手順

1. `templates/flake.nix` をルートに置き、`nix flake lock` で trs を固定する。既存の flake があるなら、`inputs.trs` と devShell の中身だけを足す
2. `templates/Spec.qnt` を `specs/<PBI>/<Module>.qnt` に複製し、ファイル名とモジュール名をそろえる
3. trs の [`examples/ci/github-actions.yml`](https://github.com/LITl-l/trs/blob/main/examples/ci/github-actions.yml) を `.github/workflows/trs.yml` に置く。固定した版を使うように、`nix run github:LITl-l/trs --` を `nix develop -c trs` に、mutation job の `nix shell …` を `nix develop .#mutation -c …` に置き換える
4. `templates/CODEOWNERS` を配置し、ブランチ保護で Code Owners のレビューを必須にする
5. エージェントのハーネス設定に `templates/claude-settings.json` 相当を入れる
6. `nix develop -c trs check specs/<PBI>/<Module>.qnt` が通ることを確かめる

trs を flake input にするのは、検査器をエージェントの書ける作業ツリーの外に置き、検査器の変更を lock の更新という PR でしか入らないようにするため。

## 守りの構造 (強い順)

1. **ブランチ保護 + CODEOWNERS:** `specs/`・flake・workflow の変更に人の承認を必須にする。仕様をエージェントが書き換えても、人の承認なしにはマージされない
2. **CI:** `trs check` と `trs conform`。未定義・重複・規則違反・不一致・非決定性を機械的に止める。conform はアダプタを bubblewrap の中で動かし、仕様と反例を見せない (GitHub の Ubuntu では sysctl の 1 行が要る。雛形に入っている)
3. **ミューテーションテスト:** 仕様を見て値を埋め込んだアダプタや、観測の弱いアダプタを見つける。遅いので、手動実行か週 1 回にする
4. **ハーネスの権限設定:** 編集ツールから `specs/` を外す。Bash 経由で迂回できるので、境界ではなく「うっかり」を防ぐ摩擦

サンドボックスはセキュリティ境界ではない。`.git` や `.jj` の中のオブジェクト、Nix ストアにある複製は隠さない (trs の README「サンドボックス」)。

## 仕様変更の流れ

1. 人が仕様を編集する (元資料が更新されたら `@source` の版も更新する)
2. `trs check` と `trs matrix` → 指摘を解消
3. レビュー: 仕様の差分と `trs matrix` の表の差分で、振る舞いの変化を確かめる
4. 同じ PR で実装とアダプタを合わせ、`trs conform` を通す

`@source` の版を更新したら、その SRC を根拠にしている AC・因子・規則を見直す (`grep 'SRC-1' specs/*/*.qnt`)。

## ツールチェーンの固定

- trs のパッケージは quint (nixpkgs の quint は Apalache を同梱し、実行時にダウンロードしない) と、Linux では bubblewrap を一緒に固定する。プロジェクトの flake.lock が trs を固定すれば、全部の版がそろう
- trs の更新は `nix flake update trs` を PR で行い、CI が通ることを確かめてからマージする。trs の終了コードや規約が変わったら、trs の README と ADR (`docs/adr/`) を読む

## ID の運用

- AC・因子・規則・OI の ID は付け直さない。廃止した番号は再利用しない
- 記録した反例 (ITF) は action 名と `nondet` の名前で再生される。action や引数の名前を変えると、古い反例は再生できなくなる

## 規模が大きくなったら

- 全入力の数が膨らんだ UC は分割する。分割の境界は振る舞いの境界 (権限ごと、画面ごと) にする
- spec は PBI 単位。同じ因子 (権限など) を多くの spec で定義するようになったら、trs に共有の仕組みを提案する。それまでは重複を許容し、`grep` で一貫性を見る

## 見ておく指標

- open な OI の数と滞留期間 (未定義が放置されていないか)
- `gap` が PR で何件見つかって、どう解消されたか (AC 追加 / `ALL_INPUTS` から除外 / OI)。除外が多い場合は注意
- `nondeterministic` の発生頻度
- ミューテーションテストの生存率
