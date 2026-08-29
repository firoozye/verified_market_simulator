module StringMap = Map.Make(String)

type risk_directive = Normal | SystemicBreach | ResidualBreach

module Make (Book : Order_book.S) = struct
  type state = {
    prev_prices : int StringMap.t;
    means : float StringMap.t;
    covariances : float StringMap.t StringMap.t;
    directives : risk_directive StringMap.t;
  }

  type params = {
    decay : float;
    systemic_threshold : float;
    residual_threshold : float;
  }

  let default_state = {
    prev_prices = StringMap.empty;
    means = StringMap.empty;
    covariances = StringMap.empty;
    directives = StringMap.empty;
  }

  let default_params = {
    decay = 0.94;
    systemic_threshold = 1.0;
    residual_threshold = 0.5;
  }

  let calculate_risk params state ~prices ~positions =
    let (returns, next_means) =
      StringMap.fold (fun asset price (ret_acc, mean_acc) ->
        match StringMap.find_opt asset state.prev_prices with
        | Some prev_p when prev_p > 0 ->
            let r = log (float_of_int price /. float_of_int prev_p) in
            let old_mean = match StringMap.find_opt asset state.means with Some m -> m | None -> 0.0 in
            let next_mean = params.decay *. old_mean +. (1.0 -. params.decay) *. r in
            (StringMap.add asset r ret_acc, StringMap.add asset next_mean mean_acc)
        | _ -> (ret_acc, mean_acc)
      ) prices (StringMap.empty, state.means)
    in

    let next_covariances =
      StringMap.fold (fun asset1 r1 acc ->
        StringMap.fold (fun asset2 r2 acc_inner ->
          let m1 = match StringMap.find_opt asset1 next_means with Some m -> m | None -> 0.0 in
          let m2 = match StringMap.find_opt asset2 next_means with Some m -> m | None -> 0.0 in
          
          let old_cov =
            match StringMap.find_opt asset1 state.covariances with
            | Some row -> (match StringMap.find_opt asset2 row with Some v -> v | None -> 0.0)
            | None -> 0.0
          in
          
          let next_cov = params.decay *. old_cov +. (1.0 -. params.decay) *. (r1 -. m1) *. (r2 -. m2) in
          
          let row = match StringMap.find_opt asset1 acc_inner with Some r -> r | None -> StringMap.empty in
          StringMap.add asset1 (StringMap.add asset2 next_cov row) acc_inner
        ) returns acc
      ) returns state.covariances
    in

    let weights =
      StringMap.fold (fun asset pos acc ->
        let price = match StringMap.find_opt asset prices with Some p -> p | None -> 0 in
        let w = float_of_int (pos * price) in
        StringMap.add asset w acc
      ) positions StringMap.empty
    in

    let portfolio_var =
      StringMap.fold (fun asset1 w1 sum ->
        StringMap.fold (fun asset2 w2 sum_inner ->
          let cov =
            match StringMap.find_opt asset1 next_covariances with
            | Some row -> (match StringMap.find_opt asset2 row with Some v -> v | None -> 0.0)
            | None -> 0.0
          in
          sum_inner +. w1 *. w2 *. cov
        ) weights sum
      ) weights 0.0
    in

    let is_systemic_breach = portfolio_var >= params.systemic_threshold in

    let next_directives =
      StringMap.fold (fun asset _ acc ->
        if is_systemic_breach then
          StringMap.add asset SystemicBreach acc
        else
          let variance =
            match StringMap.find_opt asset next_covariances with
            | Some row -> (match StringMap.find_opt asset row with Some v -> v | None -> 0.0)
            | None -> 0.0
          in
          if variance >= params.residual_threshold then
            StringMap.add asset ResidualBreach acc
          else
            StringMap.add asset Normal acc
      ) prices StringMap.empty
    in

    {
      prev_prices = prices;
      means = next_means;
      covariances = next_covariances;
      directives = next_directives;
    }
end
