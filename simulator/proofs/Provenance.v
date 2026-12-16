From Coq Require Export ZArith.
From Coq Require Export String.
From Coq Require Export List.
Import ListNotations.

Inductive transformation_type : Type :=
  | Observed
  | Inferred
  | Synthesized
  | Corrected.

Record provenance_record : Type := {
  source_file : string;
  byte_offset : Z;
  raw_event_code : Z;
  adapter_version : string;
  transformation : transformation_type;
  reason : string
}.

Record lineage_chain : Type := {
  records : list provenance_record;
  root_source_file : string;
  root_byte_offset : Z
}.

Definition create_initial_chain (src : string) (offset : Z) (code : Z) (ver : string) : lineage_chain :=
  let initial_rec := {|
    source_file := src;
    byte_offset := offset;
    raw_event_code := code;
    adapter_version := ver;
    transformation := Observed;
    reason := "Initial observed market data record"%string
  |} in
  {|
    records := [initial_rec];
    root_source_file := src;
    root_byte_offset := offset
  |}.

Definition append_record (chain : lineage_chain) (trans : transformation_type) (ver : string) (reas : string) : lineage_chain :=
  let new_rec := {|
    source_file := root_source_file chain;
    byte_offset := root_byte_offset chain;
    raw_event_code := 0%Z;
    adapter_version := ver;
    transformation := trans;
    reason := reas
  |} in
  {|
    records := records chain ++ [new_rec];
    root_source_file := root_source_file chain;
    root_byte_offset := root_byte_offset chain
  |}.

Definition record_matches_root (r : provenance_record) (src : string) (offset : Z) : Prop :=
  source_file r = src /\ byte_offset r = offset.

Definition ValidLineageChain (chain : lineage_chain) : Prop :=
  records chain <> [] /\
  Forall (fun r => record_matches_root r (root_source_file chain) (root_byte_offset chain)) (records chain).

(** Theorem 1: Initial chain is valid *)
Theorem create_initial_chain_valid : forall src offset code ver,
  ValidLineageChain (create_initial_chain src offset code ver).
Proof.
  intros src offset code ver.
  unfold ValidLineageChain, create_initial_chain.
  simpl.
  split.
  - discriminate.
  - constructor.
    + unfold record_matches_root. simpl. split; reflexivity.
    + constructor.
Qed.

(** Theorem 2: Appending a record preserves lineage chain validity *)
Theorem append_record_preserves_validity : forall chain trans ver reas,
  ValidLineageChain chain ->
  ValidLineageChain (append_record chain trans ver reas).
Proof.
  intros chain trans ver reas [Hnonempty Hforall].
  unfold ValidLineageChain, append_record.
  simpl.
  split.
  - intro Hnil.
    apply app_eq_nil in Hnil as [Hrec _].
    exact (Hnonempty Hrec).
  - apply Forall_app.
    split.
    + exact Hforall.
    + constructor.
      * unfold record_matches_root. simpl. split; reflexivity.
      * constructor.
Qed.

(** Theorem 3: Lineage root source file and byte offset remain immutable under appends *)
Theorem lineage_root_immutable : forall chain trans ver reas,
  root_source_file (append_record chain trans ver reas) = root_source_file chain /\
  root_byte_offset (append_record chain trans ver reas) = root_byte_offset chain.
Proof.
  intros chain trans ver reas.
  unfold append_record.
  simpl.
  split; reflexivity.
Qed.

(** Theorem 4: History is append-only and preserves prior records as an exact prefix *)
Theorem prefix_history_preserved : forall chain trans ver reas,
  records (append_record chain trans ver reas) = records chain ++ [{|
    source_file := root_source_file chain;
    byte_offset := root_byte_offset chain;
    raw_event_code := 0%Z;
    adapter_version := ver;
    transformation := trans;
    reason := reas
  |}].
Proof.
  intros chain trans ver reas.
  unfold append_record.
  simpl.
  reflexivity.
Qed.

(** Theorem 5: Chain length increases monotonically by 1 per transformation *)
Theorem transformation_chain_length : forall chain trans ver reas,
  length (records (append_record chain trans ver reas)) = S (length (records chain)).
Proof.
  intros chain trans ver reas.
  unfold append_record.
  simpl.
  rewrite app_length.
  simpl.
  rewrite Nat.add_1_r.
  reflexivity.
Qed.
