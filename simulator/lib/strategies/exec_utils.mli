module Slicing : sig
  val twap : total_volume:int -> steps:int -> int list
  val vwap : total_volume:int -> steps:int -> volume_curve:float list -> int list
end

module AlmgrenChriss : sig
  type trajectory_params = {
    total_volume : int;
    total_steps : int;
    risk_aversion : float;      (* Lambda *)
    temp_impact : float;         (* Eta *)
    perm_impact : float;         (* Gamma *)
    volatility : float;          (* Sigma *)
  }

  val calculate_trajectory : trajectory_params -> int list
end

module CarteaJaimungal : sig
  type params = {
    phi : float;        (* Running inventory penalty *)
    alpha : float;      (* Terminal inventory penalty *)
    lambda : float;     (* Execution intensity *)
  }

  (* target inventory position *)
  val calculate_target : params -> current_pos:int -> drift:float -> time_left:float -> int
end
