From Coq Require Import ZArith Lia.
Open Scope Z_scope.

(* Host machine word bound.
   At extraction, max_int and min_int are mapped to Stdlib.max_int / Stdlib.min_int.
   General arithmetic lemmas are proved parametrically over any M > 0,
   and instantiated to max_int (63-bit default for concrete Rocq evaluation). *)
Definition max_int : Z := 4611686018427387903%Z.
Definition min_int : Z := (- max_int - 1)%Z.

Definition in_range_M (M z : Z) : Prop := (- M - 1) <= z <= M.
Definition in_range (z : Z) : Prop := min_int <= z <= max_int.

(* Overflow-free addition check for 0 <= a <= M and 0 <= b:
   checks b <= M - a, which never overflows because M - a in [0, M]. *)
Definition add_fits_M (M a b : Z) : bool := Z.leb b (M - a).
Definition add_fits (a b : Z) : bool := Z.leb b (max_int - a).

Lemma add_fits_M_correct : forall M a b,
  0 <= a <= M ->
  0 <= b ->
  add_fits_M M a b = true <-> a + b <= M.
Proof.
  intros M a b Ha Hb.
  unfold add_fits_M.
  rewrite Z.leb_le.
  lia.
Qed.

Lemma add_fits_correct : forall a b,
  0 <= a <= max_int ->
  0 <= b ->
  add_fits a b = true <-> a + b <= max_int.
Proof.
  intros a b Ha Hb.
  exact (add_fits_M_correct max_int a b Ha Hb).
Qed.

Lemma max_int_pos : 0 < max_int.
Proof.
  unfold max_int. lia.
Qed.

Lemma max_int_large : 128 <= max_int.
Proof.
  unfold max_int. lia.
Qed.

Lemma neg_in_range_of_gt_min : forall M z,
  0 < M ->
  - M - 1 < z <= M ->
  in_range_M M (- z).
Proof.
  intros M z HM Hz.
  unfold in_range_M. lia.
Qed.

Lemma nonneg_sub_in_range : forall M a b,
  0 < M ->
  0 <= a <= M ->
  0 <= b <= M ->
  in_range_M M (a - b).
Proof.
  intros M a b HM Ha Hb.
  unfold in_range_M. lia.
Qed.

Lemma nonneg_opp_in_range : forall M a,
  0 < M ->
  0 <= a <= M ->
  in_range_M M (- a).
Proof.
  intros M a HM Ha.
  unfold in_range_M. lia.
Qed.
