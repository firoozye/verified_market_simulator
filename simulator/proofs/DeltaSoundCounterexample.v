From Coq Require Import ZArith List Lia.
Require Import proofs.Models proofs.MarketBook.
Open Scope Z_scope.

(* Why reduce_liquidity_delta_sound is stated over the resolved target.
   Stating it over the message's own id and size is false: when the message id is
   unknown, get_target_order_details falls back to the anonymous id -price.
   b0 = one resting ask {id = -100; size = 5; price = 100}; Cancel for id 999, size 8,
   price 100 is a ValidMessage, fully removes order -100 and returns delta_val = -5,
   which is neither -8 nor the size of an order with id 999 (there is none). *)

(* Why reduce_liquidity_delta_sound (DeltaSoundness.v) is stated over the target
   resolved by get_target_order_details rather than over the message's own id/size.
   A reduction for an unknown id falls back to the anonymous id (-price). If that
   resting order is smaller than the message size it is fully removed, so the delta
   is neither -msg.size nor -(size of an order stored under msg.id):
     book : one ask {id = -100; size = 5; price = 100}
     msg  : Cancel, Sell, id = 999, size = 8, price = 100   (a ValidMessage)
     delta_val = -5                                                             *)

(* One resting ask whose id is the "anonymous" id -price. *)
Definition sub : message :=
  {| event_type_val := Submit; direction := Sell; time_ns := 0;
     order_val := {| id := -100; size := 5; price := 100 |} |}.
Definition b0 : t := fst (process_message empty sub).

(* Cancel for an unknown id, size 8 > resting 5, at the same price. *)
Definition m0 : message :=
  {| event_type_val := Cancel; direction := Sell; time_ns := 1;
     order_val := {| id := 999; size := 8; price := 100 |} |}.

Lemma b0_valid : ValidBook b0.
Proof.
  pose proof (process_message_valid empty sub empty_book_valid) as H.
  unfold b0. destruct (process_message empty sub) as [nb d] eqn:E. simpl.
  apply H. apply active_valid_message. split; [simpl; lia | vm_compute; reflexivity].
Qed.

Lemma m0_valid : ValidMessage b0 m0.
Proof.
  apply active_valid_message.
  split; [simpl; lia|].
  cbn [event_type_val m0].
  replace (get_target_order_details b0 m0) with (Some (-100), 5, true) by (vm_compute; reflexivity).
  exists {| id := -100; size := 5; price := 100 |}.
  split; [vm_compute; reflexivity|]. split; [simpl; lia|].
  cbn [direction].
  eexists. split; [vm_compute; reflexivity|]. split.
  - simpl. left. reflexivity.
  - intros p l Hf. unfold b0 in Hf. vm_compute in Hf. discriminate.
Qed.

Theorem delta_sound_needs_resolved_target :
  ~ (forall (b : t) (msg : message),
      ValidBook b -> ValidMessage b msg ->
      match msg.(event_type_val) with
      | Cancel | Delete | ExecuteVisible =>
          let '(b', delta) := reduce_liquidity b msg in
          delta.(delta_val) = (- msg.(order_val).(size))%Z \/
          exists (o : Models.order), OrderMap.find msg.(order_val).(id) b.(orders) = Some o /\ delta.(delta_val) = (- o.(size))%Z
      | _ => True
      end).
Proof.
  intro H. specialize (H b0 m0 b0_valid m0_valid).
  vm_compute in H. destruct H as [H | [o [H _]]]; discriminate.
Qed.
