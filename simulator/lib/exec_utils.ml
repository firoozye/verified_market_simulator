module Slicing = struct
  let twap ~total_volume ~steps =
    if steps <= 0 then []
    else
      let base = total_volume / steps in
      let remainder = total_volume mod steps in
      let rec go acc count =
        if count = 0 then acc
        else
          let size = base + (if count <= remainder then 1 else 0) in
          go (size :: acc) (count - 1)
      in
      go [] steps

  let vwap ~total_volume ~steps ~volume_curve =
    if steps <= 0 then []
    else
      let rec go acc remaining_vol = function
        | [] -> List.rev acc
        | pct :: rest ->
            let size = int_of_float (pct *. float_of_int total_volume) in
            go (size :: acc) (remaining_vol - size) rest
      in
      let rec adjust len list =
        if len = 0 then []
        else
          match list with
          | [] -> (1.0 /. float_of_int len) :: adjust (len - 1) []
          | x :: xs -> x :: adjust (len - 1) xs
      in
      let adjusted_curve = adjust steps volume_curve in
      go [] total_volume adjusted_curve
end

module AlmgrenChriss = struct
  type trajectory_params = {
    total_volume : int;
    total_steps : int;
    risk_aversion : float;
    temp_impact : float;
    perm_impact : float;
    volatility : float;
  }

  let calculate_trajectory params =
    let lambda = params.risk_aversion in
    let sigma = params.volatility in
    let eta = params.temp_impact in
    let gamma = params.perm_impact in
    let kappa = sqrt (lambda *. (sigma ** 2.0) /. (eta -. 0.5 *. gamma)) in
    let rec compute_steps acc j =
      if j > params.total_steps then List.rev acc
      else
        let t_j = float_of_int j in
        let t_total = float_of_int params.total_steps in
        let ratio =
          if kappa = 0.0 || t_total = 0.0 then (t_total -. t_j) /. t_total
          else sinh (kappa *. (t_total -. t_j)) /. sinh (kappa *. t_total)
        in
        let target_pos = int_of_float (ratio *. float_of_int params.total_volume) in
        compute_steps (target_pos :: acc) (j + 1)
    in
    compute_steps [] 0
end

module CarteaJaimungal = struct
  type params = {
    phi : float;
    alpha : float;
    lambda : float;
  }

  let calculate_target params ~current_pos ~drift ~time_left =
    let skew = drift *. params.lambda /. (2.0 *. params.phi) in
    let decayed_pos = float_of_int current_pos *. exp (-. sqrt (params.phi) *. time_left) in
    int_of_float (decayed_pos +. skew)
end
