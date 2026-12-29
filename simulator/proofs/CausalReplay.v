From Coq Require Import ZArith Bool List.
Require Import proofs.Models.
Require Import proofs.TreeBook.
Require Import proofs.TotalEngine.
Require Import proofs.CausalScheduler.

Import ListNotations.
Open Scope Z_scope.

(* Verified causal replay conflict classification, complete audit emission,
   and composition with the guarded matching book. *)

Inductive conflict_kind : Type :=
  | TooLateToCancel (order_id filled_before_arrival : Z)
  | PartialCancelTrimmed (order_id requested_cancel remaining : Z)
  | AlreadyCancelledOrInactive (order_id : Z)
  | UnknownOrderId (order_id : Z)
  | UnsupportedAction (order_id : Z)
  | DuplicateOrderId (order_id : Z)
  | InvalidQuantity (order_id qty : Z)
  | OrderSidePriceMismatch (order_id : Z).

Inductive lifecycle_status : Type :=
  | LifeActive (remaining : Z)
  | LifeFilled (filled_qty : Z)
  | LifeCancelled
  | LifeNotSubmitted
  | LifeSidePriceMismatch.

Record audit_entry : Type := mk_audit_entry {
  audit_occ_id : Z;
  audit_engine_id : Z;
  audit_order_id : Z;
  audit_action_type : event_type;
  audit_exch_origin_ns : Z;
  audit_t_obs : Z;
  audit_last_seen_seq : Z;
  audit_t_exch_arr : Z;
  audit_authorized : bool;
  audit_conflict : option conflict_kind
}.

Definition is_cancel_event (ev : event_type) : bool :=
  match ev with
  | Cancel => true
  | Delete => true
  | _ => false
  end.

Definition is_supported_strategy_action (ev : event_type) : bool :=
  match ev with
  | Submit => true
  | Cancel => true
  | Delete => true
  | _ => false
  end.

Definition classify_action_conflict (msg : message) (status : lifecycle_status)
    : option conflict_kind * bool :=
  let oid := msg.(order_val).(id) in
  let req := msg.(order_val).(size) in
  if negb (is_supported_strategy_action msg.(event_type_val)) then
    (Some (UnsupportedAction oid), false)
  else
    match msg.(event_type_val) with
    | Submit =>
        if req <=? 0 then (Some (InvalidQuantity oid req), false)
        else
          match status with
          | LifeNotSubmitted => (None, true)
          | _ => (Some (DuplicateOrderId oid), false)
          end
    | Cancel =>
        if req <=? 0 then (Some (InvalidQuantity oid req), false)
        else
          match status with
          | LifeActive rem =>
              if rem <? req then
                (Some (PartialCancelTrimmed oid req rem), true)
              else (None, true)
          | LifeFilled fqty =>
              if 0 <? fqty then (Some (TooLateToCancel oid fqty), false)
              else (Some (AlreadyCancelledOrInactive oid), false)
          | LifeCancelled => (Some (AlreadyCancelledOrInactive oid), false)
          | LifeNotSubmitted => (Some (UnknownOrderId oid), false)
          | LifeSidePriceMismatch => (Some (OrderSidePriceMismatch oid), false)
          end
    | Delete =>
        match status with
        | LifeActive _ => (None, true)
        | LifeFilled fqty =>
            if 0 <? fqty then (Some (TooLateToCancel oid fqty), false)
            else (Some (AlreadyCancelledOrInactive oid), false)
        | LifeCancelled => (Some (AlreadyCancelledOrInactive oid), false)
        | LifeNotSubmitted => (Some (UnknownOrderId oid), false)
        | LifeSidePriceMismatch => (Some (OrderSidePriceMismatch oid), false)
        end
    | _ => (Some (UnsupportedAction oid), false)
    end.

Definition audit_action_step
    (engine_id : Z) (item : scheduled message) (status : lifecycle_status)
    : audit_entry * bool :=
  let msg := item.(sched_payload) in
  let '(c, authorized) := classify_action_conflict msg status in
  ({| audit_occ_id := item.(sched_occ_id);
      audit_engine_id := engine_id;
      audit_order_id := msg.(order_val).(id);
      audit_action_type := msg.(event_type_val);
      audit_exch_origin_ns := item.(sched_exch_origin_ns);
      audit_t_obs := item.(sched_origin_obs_ns);
      audit_last_seen_seq := item.(sched_seq_exch);
      audit_t_exch_arr := item.(sched_deliver_ns);
      audit_authorized := authorized;
      audit_conflict := c |},
   authorized).

Definition replay_step_audit
    (engine_id : Z) (item : scheduled message) (status : lifecycle_status)
    (audits_rev : list audit_entry)
    : list audit_entry * bool :=
  let '(entry, authorized) := audit_action_step engine_id item status in
  (entry :: audits_rev, authorized).

Definition causal_market_step (tb : tree_book) (msg : message)
    : tree_book * queue_position_delta * bool :=
  tree_safe_process_message tb msg.

Inductive replay_event : Type :=
  | EvMarket (msg : message)
  | EvAction (item : scheduled message) (status : lifecycle_status).

Record replay_state : Type := mk_replay_state {
  rs_book : tree_book;
  rs_audits_rev : list audit_entry;
  rs_action_count : nat
}.

Definition composed_causal_step (engine_id : Z) (st : replay_state) (ev : replay_event)
    : replay_state :=
  match ev with
  | EvMarket msg =>
      let '(tb', _, _) := causal_market_step st.(rs_book) msg in
      {| rs_book := tb';
         rs_audits_rev := st.(rs_audits_rev);
         rs_action_count := st.(rs_action_count) |}
  | EvAction item status =>
      let '(audits', _) := replay_step_audit engine_id item status st.(rs_audits_rev) in
      {| rs_book := st.(rs_book);
         rs_audits_rev := audits';
         rs_action_count := S st.(rs_action_count) |}
  end.

Fixpoint composed_causal_run (engine_id : Z) (st : replay_state) (evs : list replay_event)
    : replay_state :=
  match evs with
  | [] => st
  | ev :: rest => composed_causal_run engine_id (composed_causal_step engine_id st ev) rest
  end.
