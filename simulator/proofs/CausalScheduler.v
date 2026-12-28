From Coq Require Import ZArith Bool List Lia.
Require Import proofs.MachineInt.

Import ListNotations.
Open Scope Z_scope.

(* Pure deterministic two-clock causal scheduler.
   Separates causal event ordering, temporal admissibility, per-frame delivery
   acknowledgement, and equal-time tie-breaking from unverified delay sampling and I/O. *)

Record scheduled (A : Type) : Type := mk_scheduled {
  sched_occ_id : Z;
  sched_deliver_ns : Z;
  sched_exch_origin_ns : Z;
  sched_origin_obs_ns : Z;
  sched_decision_ns : Z;
  sched_send_ns : Z;
  sched_seq_exch : Z;
  sched_local_seq : Z;
  sched_payload : A
}.

Arguments mk_scheduled {A}.
Arguments sched_occ_id {A}.
Arguments sched_deliver_ns {A}.
Arguments sched_exch_origin_ns {A}.
Arguments sched_origin_obs_ns {A}.
Arguments sched_decision_ns {A}.
Arguments sched_send_ns {A}.
Arguments sched_seq_exch {A}.
Arguments sched_local_seq {A}.
Arguments sched_payload {A}.

Definition safe_add_ns (base delta : Z) : Z :=
  let d := Z.max 0 delta in
  if andb (0 <=? base) (MachineInt.max_int - d <? base) then MachineInt.max_int
  else base + d.

Definition sched_ltb {A : Type} (x y : scheduled A) : bool :=
  orb (x.(sched_deliver_ns) <? y.(sched_deliver_ns))
      (andb (x.(sched_deliver_ns) =? y.(sched_deliver_ns))
            (x.(sched_local_seq) <? y.(sched_local_seq))).

Fixpoint insert_sorted {A : Type} (item : scheduled A) (xs : list (scheduled A)) : list (scheduled A) :=
  match xs with
  | [] => [item]
  | x :: rest =>
      if sched_ltb item x then item :: xs
      else x :: insert_sorted item rest
  end.

Fixpoint pop_ready {A : Type} (up_to : Z) (xs : list (scheduled A)) : list (scheduled A) * list (scheduled A) :=
  match xs with
  | [] => ([], [])
  | x :: rest =>
      if x.(sched_deliver_ns) <=? up_to then
        let '(r, rem) := pop_ready up_to rest in
        (x :: r, rem)
      else ([], xs)
  end.

Record sched_state (F A : Type) : Type := mk_sched_state {
  preserve_feed_order : bool;
  last_feed_deliver_ns : option Z;
  last_delivered_seq_exch : option Z;
  max_delivered_seq_exch : option Z;
  next_occ_id : Z;
  next_feed_local_seq : Z;
  next_action_seq : Z;
  feeds : list (scheduled F);
  actions : list (scheduled A)
}.

Arguments mk_sched_state {F A}.
Arguments preserve_feed_order {F A}.
Arguments last_feed_deliver_ns {F A}.
Arguments last_delivered_seq_exch {F A}.
Arguments max_delivered_seq_exch {F A}.
Arguments next_occ_id {F A}.
Arguments next_feed_local_seq {F A}.
Arguments next_action_seq {F A}.
Arguments feeds {F A}.
Arguments actions {F A}.

Definition create_sched {F A : Type} (preserve_order : bool) : sched_state F A :=
  {| preserve_feed_order := preserve_order;
     last_feed_deliver_ns := None;
     last_delivered_seq_exch := None;
     max_delivered_seq_exch := None;
     next_occ_id := 0;
     next_feed_local_seq := 0;
     next_action_seq := 0;
     feeds := [];
     actions := [] |}.

Definition schedule_feed_at {F A : Type}
    (st : sched_state F A) (t_exch t_obs_raw seq_exch : Z) (payload : F)
    : option (sched_state F A * Z) :=
  if t_obs_raw <? t_exch then None
  else
    let t_obs :=
      if st.(preserve_feed_order) then
        match st.(last_feed_deliver_ns) with
        | Some prev => Z.max t_obs_raw prev
        | None => t_obs_raw
        end
      else t_obs_raw
    in
    let item :=
      {| sched_occ_id := st.(next_occ_id);
         sched_deliver_ns := t_obs;
         sched_exch_origin_ns := t_exch;
         sched_origin_obs_ns := t_obs;
         sched_decision_ns := t_obs;
         sched_send_ns := t_obs;
         sched_seq_exch := seq_exch;
         sched_local_seq := st.(next_feed_local_seq);
         sched_payload := payload |}
    in
    Some (
      {| preserve_feed_order := st.(preserve_feed_order);
         last_feed_deliver_ns := Some t_obs;
         last_delivered_seq_exch := st.(last_delivered_seq_exch);
         max_delivered_seq_exch := st.(max_delivered_seq_exch);
         next_occ_id := st.(next_occ_id) + 1;
         next_feed_local_seq := st.(next_feed_local_seq) + 1;
         next_action_seq := st.(next_action_seq);
         feeds := insert_sorted item st.(feeds);
         actions := st.(actions) |},
      t_obs).

Definition schedule_feed_delay {F A : Type}
    (st : sched_state F A) (t_exch delay_ns seq_exch : Z) (payload : F)
    : option (sched_state F A * Z) :=
  if orb (delay_ns <? 0) (MachineInt.max_int <? t_exch) then None
  else
    let t_obs_raw := safe_add_ns t_exch delay_ns in
    schedule_feed_at st t_exch t_obs_raw seq_exch payload.

(* Per-frame delivery acknowledgement: advances visible sequence history
   only after an individual frame is delivered to the strategy. *)
Definition ack_feed_delivery {F A : Type}
    (st : sched_state F A) (seq_exch : Z) : sched_state F A :=
  let max' :=
    match st.(max_delivered_seq_exch) with
    | None => Some seq_exch
    | Some m => Some (Z.max m seq_exch)
    end
  in
  {| preserve_feed_order := st.(preserve_feed_order);
     last_feed_deliver_ns := st.(last_feed_deliver_ns);
     last_delivered_seq_exch := Some seq_exch;
     max_delivered_seq_exch := max';
     next_occ_id := st.(next_occ_id);
     next_feed_local_seq := st.(next_feed_local_seq);
     next_action_seq := st.(next_action_seq);
     feeds := st.(feeds);
     actions := st.(actions) |}.

Definition schedule_action_at {F A : Type}
    (st : sched_state F A) (t_exch_origin t_obs t_decision t_send t_arr : Z) (payload : A)
    : option (sched_state F A * Z) :=
  if negb (andb (t_exch_origin <=? t_obs)
                (andb (t_obs <=? t_decision)
                      (andb (t_decision <=? t_send) (t_send <=? t_arr))))
  then None
  else
    let seen_seq :=
      match st.(last_delivered_seq_exch) with
      | Some s => s
      | None => -1
      end
    in
    let item :=
      {| sched_occ_id := st.(next_occ_id);
         sched_deliver_ns := t_arr;
         sched_exch_origin_ns := t_exch_origin;
         sched_origin_obs_ns := t_obs;
         sched_decision_ns := t_decision;
         sched_send_ns := t_send;
         sched_seq_exch := seen_seq;
         sched_local_seq := st.(next_action_seq);
         sched_payload := payload |}
    in
    Some (
      {| preserve_feed_order := st.(preserve_feed_order);
         last_feed_deliver_ns := st.(last_feed_deliver_ns);
         last_delivered_seq_exch := st.(last_delivered_seq_exch);
         max_delivered_seq_exch := st.(max_delivered_seq_exch);
         next_occ_id := st.(next_occ_id) + 1;
         next_feed_local_seq := st.(next_feed_local_seq);
         next_action_seq := st.(next_action_seq) + 1;
         feeds := st.(feeds);
         actions := insert_sorted item st.(actions) |},
      t_arr).

Definition schedule_action_delay {F A : Type}
    (st : sched_state F A) (t_exch_origin t_obs proc_delay_ns order_delay_ns : Z) (payload : A)
    : option (sched_state F A * Z) :=
  if orb (orb (proc_delay_ns <? 0) (order_delay_ns <? 0))
         (orb (t_obs <? t_exch_origin) (MachineInt.max_int <? t_obs))
  then None
  else
    let t_decision := safe_add_ns t_obs proc_delay_ns in
    let t_send := t_decision in
    let t_arr := safe_add_ns t_send order_delay_ns in
    schedule_action_at st t_exch_origin t_obs t_decision t_send t_arr payload.

(* Queue removal is separated from per-frame delivery acknowledgement:
   pop_ready_feeds leaves last_delivered_seq_exch unchanged until ack_feed_delivery. *)
Definition pop_ready_feeds {F A : Type}
    (st : sched_state F A) (up_to_obs_ns : Z)
    : list (scheduled F) * sched_state F A :=
  let '(ready, rest) := pop_ready up_to_obs_ns st.(feeds) in
  (ready,
   {| preserve_feed_order := st.(preserve_feed_order);
      last_feed_deliver_ns := st.(last_feed_deliver_ns);
      last_delivered_seq_exch := st.(last_delivered_seq_exch);
      max_delivered_seq_exch := st.(max_delivered_seq_exch);
      next_occ_id := st.(next_occ_id);
      next_feed_local_seq := st.(next_feed_local_seq);
      next_action_seq := st.(next_action_seq);
      feeds := rest;
      actions := st.(actions) |}).

Definition pop_ready_actions {F A : Type}
    (st : sched_state F A) (up_to_exch_ns : Z)
    : list (scheduled A) * sched_state F A :=
  let '(ready, rest) := pop_ready up_to_exch_ns st.(actions) in
  (ready,
   {| preserve_feed_order := st.(preserve_feed_order);
      last_feed_deliver_ns := st.(last_feed_deliver_ns);
      last_delivered_seq_exch := st.(last_delivered_seq_exch);
      max_delivered_seq_exch := st.(max_delivered_seq_exch);
      next_occ_id := st.(next_occ_id);
      next_feed_local_seq := st.(next_feed_local_seq);
      next_action_seq := st.(next_action_seq);
      feeds := st.(feeds);
      actions := rest |}).

Definition next_feed_deliver_ns {F A : Type} (st : sched_state F A) : option Z :=
  match st.(feeds) with
  | x :: _ => Some x.(sched_deliver_ns)
  | [] => None
  end.

Definition next_action_deliver_ns {F A : Type} (st : sched_state F A) : option Z :=
  match st.(actions) with
  | x :: _ => Some x.(sched_deliver_ns)
  | [] => None
  end.

Inductive next_due_kind : Type :=
  | DueAction (t : Z)
  | DueFeed (t : Z)
  | DueNone.

(* Explicit equal-time tie-breaking: pending actions due by up_to_ns take precedence
   over pending feeds when action arrival <= feed delivery. *)
Definition next_due {F A : Type} (st : sched_state F A) (up_to_ns : Z) : next_due_kind :=
  match next_action_deliver_ns st, next_feed_deliver_ns st with
  | Some ta, Some tf =>
      if andb (ta <=? up_to_ns) (ta <=? tf) then DueAction ta
      else if tf <=? up_to_ns then DueFeed tf
      else DueNone
  | Some ta, None =>
      if ta <=? up_to_ns then DueAction ta else DueNone
  | None, Some tf =>
      if tf <=? up_to_ns then DueFeed tf else DueNone
  | None, None => DueNone
  end.
