module type S = sig
  type t
  val init : string -> t
  val subscribe : t -> (Models.message -> unit) -> unit
  val start : t -> unit
  val stop : t -> unit
end
