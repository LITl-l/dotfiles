/// PBI-123 プロジェクト設定の編集
///
/// @source SRC-1 仕様書 https://wiki.example.com/spec/project-settings rev 14 (2026-10-01)
/// @source SRC-2 デザイン https://www.figma.com/file/XXXX 設定画面 v3.2
/// @story US-01 プロジェクトメンバーとして、設定項目を追加・変更・削除したい。チームの運用ルールを画面上で揃えられるように。
/// @issue OI-01 open 並び順に「作成日順」を含めるかデザインと仕様書で食い違う https://tracker.example.com/123 affects=SortOrder
/// @issue OI-02 resolved 削除に確認ダイアログを出すか → 出さない (SRC-1 rev 14 に反映済み) https://tracker.example.com/120 affects=BasicSaved
/// @limit 保存完了のトーストとエラーの文言は検査しない (観測は ui / draft / saved だけ。デザインレビューで確かめる)
/// @limit 2 人が同時に保存する場合は検査しない (並行性は trs の範囲外)
///
/// 人が所有する: 型 / AC の pre・post / Inv_* / Witness_*。AI が書いてよいのは action 本体のみ。
module Settings {

  // ---------- 因子 (型つき水準) ----------

  /// @factor 権限 @status fixed @basis SRC-1 §2.1
  type Role = Admin | Editor | Viewer
  /// @factor 操作 @status fixed @basis SRC-1 §3.1 @coverage all
  type Op = Add | Change | Delete
  /// @factor 通信 @status fixed @basis SRC-1 §4.3
  type Net = NetOk | NetFail
  /// @factor 並び順 @status tentative @basis SRC-2 設定画面 @issue OI-01
  type SortOrder = ByName | ByUpdated

  /// @outcome 保存結果
  type Result = Saved | KeptWithError | Rejected
  /// @outcome 一覧表示
  type Listing = | ShownInOrder

  pure val ROLES = Set(Admin, Editor, Viewer)
  pure val OPS = Set(Add, Change, Delete)
  pure val NETS = Set(NetOk, NetFail)

  type Input = { role: Role, op: Op, net: Net }

  pure val ALL_INPUTS: Set[Input] =
    tuples(ROLES, OPS, NETS).map(t => { role: t._1, op: t._2, net: t._3 })

  // ---------- UC-01 設定を変更して保存する ----------

  type AC = BasicSaved | NetFailKept | ViewerDenied
  pure val ACS = Set(BasicSaved, NetFailKept, ViewerDenied)

  /// AC のメタデータ。given/when/then は人が読む文章で、検査対象は pre / post。
  ///
  /// BasicSaved   = UC-01/AC-基本正常-001 管理者・編集者が操作すると変更が保存される
  ///   @given <role> のユーザーがログイン済みであること
  ///   @when <op> を行う
  ///   @then 変更内容が保存される / 保存完了のトーストが表示される
  ///   @coverage all @basis SRC-1 §3.1, SRC-2 設定画面
  /// NetFailKept  = UC-01/AC-代替準正常-001 保存時に通信が失敗しても入力を保持し、再保存できる
  ///   @given <role> のユーザーがログイン済みであること / 保存リクエストが通信エラーになる状態であること
  ///   @when <op> を行う
  ///   @then 入力内容が保持されたままエラーが表示される / 再度保存すると変更内容が保存される
  ///   @witness Witness_RetrySaved @basis SRC-1 §4.3
  /// ViewerDenied = UC-01/AC-例外例外-001 閲覧者は操作できない
  ///   @given 閲覧者のユーザーがログイン済みであること
  ///   @when <op> を試みる
  ///   @then 操作は拒否され変更は保存されない
  ///   @basis SRC-1 §2.1
  pure def acId(ac: AC): str = match ac {
    | BasicSaved   => "UC-01/AC-基本正常-001"
    | NetFailKept  => "UC-01/AC-代替準正常-001"
    | ViewerDenied => "UC-01/AC-例外例外-001"
  }

  pure def pre(ac: AC, i: Input): bool = match ac {
    | BasicSaved   => Set(Admin, Editor).contains(i.role) and i.net == NetOk
    | NetFailKept  => Set(Admin, Editor).contains(i.role) and i.net == NetFail
    | ViewerDenied => i.role == Viewer
  }

  pure def post(ac: AC, i: Input): Result = match ac {
    | BasicSaved   => Saved
    | NetFailKept  => KeptWithError
    | ViewerDenied => Rejected
  }

  pure def matching(i: Input): Set[AC] = ACS.filter(ac => pre(ac, i))

  // ---------- 設計の検査 (静的) ----------
  /// 未定義: どの AC も当たらない入力
  pure val Gaps: Set[Input] = ALL_INPUTS.filter(i => matching(i).size() == 0)
  /// 重複: 2 つ以上の AC が当たる入力
  pure val Overlaps: Set[Input] = ALL_INPUTS.filter(i => matching(i).size() > 1)
  /// 空虚: どの入力にも当たらない AC
  pure val Vacuous: Set[str] = ACS.filter(ac => not(ALL_INPUTS.exists(i => pre(ac, i)))).map(acId)

  // getOnlyElement は Apalache 0.62.4 の変換で内部エラーになるため fold で書く
  pure def decide(i: Input): Result =
    ACS.fold(Rejected, (acc, ac) => if (pre(ac, i)) post(ac, i) else acc)

  /// @rule R-01 @ears ubiquitous @basis SRC-1 §2.1
  /// システムは閲覧者による設定の変更を一切保存してはならない
  pure val R01: bool = ALL_INPUTS.forall(i => i.role == Viewer implies decide(i) != Saved)

  // ---------- UC-02 設定一覧を並べ替える ----------

  /// UC-02/AC-基本正常-001 一覧を指定した順で並べ替えられる
  ///   @when 一覧を <sort_order> で並べ替える
  ///   @then 一覧が <sort_order> で表示される
  ///   @basis SRC-2 設定画面
  pure def sortListing(s: SortOrder): Listing = ShownInOrder

  // ---------- 保存フロー (状態あり): 決定表 decide をそのまま遷移に使う ----------
  type Ui = Editing | Saving | ErrorShown | Done | Denied
  type Draft = Empty | Edited

  var role: Role
  var op: Op
  /// @observe
  var ui: Ui
  /// @observe
  var draft: Draft
  /// @observe
  var saved: bool
  var hadError: bool

  /// 再生用: 初期値を外から指定する
  action initWith(r: Role, o: Op): bool = all {
    role' = r, op' = o,
    ui' = Editing, draft' = Empty, saved' = false, hadError' = false,
  }

  action init = {
    nondet r = ROLES.oneOf()
    nondet o = OPS.oneOf()
    initWith(r, o)
  }

  action edit = all {
    ui == Editing,
    draft' = Edited,
    role' = role, op' = op, ui' = ui, saved' = saved, hadError' = hadError,
  }

  action save = all {
    ui == Editing, draft == Edited,
    ui' = Saving,
    role' = role, op' = op, draft' = draft, saved' = saved, hadError' = hadError,
  }

  // 通信の成否は環境が非決定的に選ぶ。結果は決定表が決める。
  action respond(n: Net): bool = all {
    ui == Saving,
    match decide({ role: role, op: op, net: n }) {
      | Saved => all { ui' = Done, saved' = true, hadError' = hadError }
      | KeptWithError => all { ui' = ErrorShown, saved' = saved, hadError' = true }
      | Rejected => all { ui' = Denied, saved' = saved, hadError' = hadError }
    },
    role' = role, op' = op, draft' = draft,
  }

  action retry = all {
    ui == ErrorShown,
    ui' = Saving,
    role' = role, op' = op, draft' = draft, saved' = saved, hadError' = hadError,
  }

  action step = any {
    edit,
    save,
    nondet n = NETS.oneOf()
    respond(n),
    retry,
  }

  // ---------- 不変条件 (人が所有) ----------
  /// @rule R-02 @ears unwanted @basis SRC-1 §4.3
  /// 保存中に通信が失敗した場合、システムは入力内容を保持したままエラーを表示しなければならない
  val Inv_KeepDraftOnError: bool = ui == ErrorShown implies draft == Edited
  /// @rule R-01 (状態側) 閲覧者は保存に到達しない
  val Inv_ViewerNeverSaves: bool = role == Viewer implies not(saved)

  // ---------- witness: AC が到達可能であることの証拠 ----------
  /// @ac UC-01/AC-代替準正常-001 失敗のあと再保存して保存に至る
  val Witness_RetrySaved: bool = hadError and saved
}
