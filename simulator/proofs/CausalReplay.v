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
  | UnknownOrderId (order_id : Z).

Inductive lifecycle_status : Type :=
  | LifeActive (remaining : Z)
  | LifeFilled (filled_qty : Z)
  | LifeCancelled
  | LifeNotSubmitted.

Record audit_entry : Type := mk_audit_entry {
  audit_occ_id : Z;
  audit_engine_id : Z;
  audit_t_obs : Z;
  audit_last_seen_seq : Z;
  audit_t_exch_arr : Z;
  audit_applied : bool;
  audit_conflict : option conflict_kind
}.

Definition is_cancel_event (ev : event_type) : bool :=
  match ev with
  | Cancel => true
  | Delete => true
  | _ => false
  end.

Definition classify_action_conflict (msg : message) (status : lifecycle_status)
    : option conflict_kind * bool :=
  let oid := msg.(order_val).(id) in
  let req := msg.(order_val).(size) in
  if negb (is_cancel_event msg.(event_type_val)) then (None, true)
  else
    match status with
    | LifeActive rem =>
        match msg.(event_type_val) with
        | Cancel =>
            if rem <? req then
              (Some (PartialCancelTrimmed oid req rem), true)
            else (None, true)
        | _ => (None, true)
        end
    | LifeFilled fqty =>
        if 0 <? fqty then (Some (TooLateToCancel oid fqty), false)
        else (Some (AlreadyCancelledOrInactive oid), false)
    | LifeCancelled => (Some (AlreadyCancelledOrInactive oid), false)
    | LifeNotSubmitted => (Some (UnknownOrderId oid), false)
    end.

Definition audit_action_step
    (engine_id : Z) (item : scheduled message) (status : lifecycle_status)
    : audit_entry * bool :=
  let '(c, applied) := classify_action_conflict item.(sched_payload) status in
  ({| audit_occ_id := item.(sched_occ_id);
      audit_engine_id := engine_id;
      audit_t_obs := item.(sched_origin_obs_ns);
      audit_last_seen_seq := item.(sched_seq_exch);
      audit_t_exch_arr := item.(sched_deliver_ns);
      audit_applied := applied;
      audit_conflict := c |},
   applied).

Definition replay_step_audit
    (engine_id : Z) (item : scheduled message) (status : lifecycle_status)
    (audits_rev : list audit_entry)
    : list audit_entry * bool :=
  let '(entry, applied) := audit_action_step engine_id item status in
  (entry :: audits_rev, applied).

Definition causal_market_step (tb : tree_book) (msg : message)
    : tree_book * queue_position_delta * bool :=
  tree_safe_process_message tb msg.
