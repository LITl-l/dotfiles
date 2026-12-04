/// <PBI> <タイトル>
///
/// @source SRC-1 仕様書 <URL> rev <版> (<日付>)
/// @story US-01 <誰>として、<何>をしたい。<なぜ>。
/// @issue OI-01 open <未決事項> <チケット URL> affects=<AC>
/// @limit <検査しないこと> (<代わりにどう確かめるか>)
///
/// 人が所有する: 型 / AC の pre・post / @rule / Inv_* / Witness_*。AI が書いてよいのは action 本体のみ。
/// ファイル名の stem をモジュール名と同じにする (trs の既定の --main)。
module Spec {

  // ---------- 因子と結果 ----------

  /// @factor 権限 @basis SRC-1 §<節>
  type Role = Member | Guest
  /// @factor 通信 @basis SRC-1 §<節>
  type Net = NetOk | NetFail

  /// @outcome 申請の結果
  type Result = Accepted | KeptWithError | Rejected

  type Input = { role: Role, net: Net }

  pure val ROLES = Set(Member, Guest)
  pure val NETS = Set(NetOk, NetFail)
  pure val ALL_INPUTS: Set[Input] = tuples(ROLES, NETS).map(t => { role: t._1, net: t._2 })

  // ---------- 受け入れ基準 ----------

  type AC = Basic | NetError | GuestDenied
  pure val ACS = Set(Basic, NetError, GuestDenied)

  /// Basic       = UC-01/AC-基本正常-001 会員が申請すると受け付けられる   @basis SRC-1 §<節>
  /// NetError    = UC-01/AC-代替準正常-001 通信が失敗しても入力を保持する  @witness Witness_RetryAccepted
  /// GuestDenied = UC-01/AC-例外例外-001 ゲストは申請できない           @basis SRC-1 §<節>
  pure def acId(ac: AC): str = match ac {
    | Basic       => "UC-01/AC-基本正常-001"
    | NetError    => "UC-01/AC-代替準正常-001"
    | GuestDenied => "UC-01/AC-例外例外-001"
  }

  pure def pre(ac: AC, i: Input): bool = match ac {
    | Basic       => i.role == Member and i.net == NetOk
    | NetError    => i.role == Member and i.net == NetFail
    | GuestDenied => i.role == Guest
  }

  pure def post(ac: AC, i: Input): Result = match ac {
    | Basic       => Accepted
    | NetError    => KeptWithError
    | GuestDenied => Rejected
  }

  /// 状態を持たない振る舞いのオラクル。trs conform が ALL_INPUTS の全入力で実装と比べる。
  pure def decide(i: Input): Result =
    ACS.fold(Rejected, (acc, ac) => if (pre(ac, i)) post(ac, i) else acc)

  /// @rule R-01 @basis SRC-1 §<節>
  /// システムはゲストの申請を受け付けてはならない
  pure val R01: bool = ALL_INPUTS.forall(i => i.role == Guest implies decide(i) != Accepted)

  // ---------- 状態を持つ流れ ----------

  type Ui = Editing | Sending | ErrorShown | Done | Denied

  var role: Role
  /// @observe
  var ui: Ui
  /// @observe
  var accepted: bool
  var hadError: bool

  /// 再生用: init で選んだ値を外から渡す (引数名を nondet の名前とそろえる)
  action initWith(r: Role): bool = all {
    role' = r, ui' = Editing, accepted' = false, hadError' = false,
  }

  action init = {
    nondet r = ROLES.oneOf()
    initWith(r)
  }

  action submit = all {
    ui == Editing,
    ui' = Sending,
    role' = role, accepted' = accepted, hadError' = hadError,
  }

  // 通信の成否は環境が選ぶ。結果は decide が決める。
  action respond(n: Net): bool = all {
    ui == Sending,
    match decide({ role: role, net: n }) {
      | Accepted => all { ui' = Done, accepted' = true, hadError' = hadError }
      | KeptWithError => all { ui' = ErrorShown, accepted' = accepted, hadError' = true }
      | Rejected => all { ui' = Denied, accepted' = accepted, hadError' = hadError }
    },
    role' = role,
  }

  action retry = all {
    ui == ErrorShown,
    ui' = Sending,
    role' = role, accepted' = accepted, hadError' = hadError,
  }

  action step = any {
    submit,
    nondet n = NETS.oneOf()
    respond(n),
    retry,
  }

  // ---------- 不変条件と witness (人が所有) ----------

  /// @rule R-01 (状態側) ゲストは受け付けに到達しない
  val Inv_GuestNeverAccepted: bool = role == Guest implies not(accepted)
  /// @rule R-02 @basis SRC-1 §<節> 拒否の表示はゲストにだけ出る
  val Inv_DeniedOnlyGuest: bool = ui == Denied implies role == Guest

  /// @ac UC-01/AC-代替準正常-001 失敗のあと再送して受け付けに至る
  val Witness_RetryAccepted: bool = hadError and accepted
}
