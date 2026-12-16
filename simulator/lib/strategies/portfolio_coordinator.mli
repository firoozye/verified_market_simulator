type risk_directive = Normal | SystemicBreach | ResidualBreach

module Make (Book : Order_book.S) : sig
  type state = {
    (* Previous price: asset -> price *)
    prev_prices : int Map.Make(String).t;
    (* Exponentially weighted mean returns: asset -> float *)
    means : float Map.Make(String).t;
    (* Covariance matrix: asset1 -> asset2 -> covariance *)
    covariances : float Map.Make(String).t Map.Make(String).t;
    (* Current risk directives for each asset *)
    directives : risk_directive Map.Make(String).t;
  }

  type params = {
    (* Decay factor lambda, typically 0.94 for daily returns or higher for intraday bars *)
    decay : float;
    systemic_threshold : float;
    residual_threshold : float;
  }

  val default_state : state
  val default_params : params

  (* Updates the covariance matrix in place with O(1) allocations using EWMC *)
  val calculate_risk :
    params ->
    state ->
    prices:int Map.Make(String).t ->
    positions:int Map.Make(String).t ->
    state
end
