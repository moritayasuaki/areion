import Areion
import Lean

/-! Fail the check if a main result uses a proof hole, an unchecked
    computation, or an axiom outside Lean's usual logical foundations. -/
open Lean in
run_cmd do
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  for decl in [``Areion.mix_xor, ``Areion.invMix_xor, ``Areion.key_walk, ``Areion.vex_keys,
      ``Areion.Many.coverage, ``Areion.Many.advance, ``Areion.Many.exactly_once, ``Areion.Many.addresses,
      ``Areion.Wide.initialized, ``Areion.Wide.vector_correct, ``Areion.Wide.packing_bijective,
      ``Areion.Wide.eight_correct, ``Areion.Wide.exact_coverage, ``Areion.Wide.column_bounds,
      ``Areion.Wide.disjoint, ``Areion.Wide.zmm_layout, ``Areion.Wide.zmm_offset,
      ``Areion.program_correct, ``Areion.spec_inverse_forward,
      ``Areion.spec_forward_inverse, ``Areion.Safety.access_bounds,
      ``Areion.Safety.exact_coverage, ``Areion.Safety.distinct_registers,
      ``Areion.Safety.snapshot_result, ``Areion.Safety.unchanged_outside,
      ``Areion.Portable.wasm_correct, ``Areion.Portable.table_correct,
      ``Areion.Portable.t0_extract, ``Areion.Portable.gpu_correct,
      ``Areion.bytes_correct, ``Areion.bytes_unchanged_outside,
      ``Areion.Batch.index_fits, ``Areion.Batch.coverage,
      ``Areion.Batch.state_bounds, ``Areion.Batch.disjoint,
      ``Areion.Batch.constant_bounds,
      ``Areion.NoWrap.last_byte_iff, ``Areion.NoWrap.exact_footprint,
      ``Areion.NoWrap.transfer_safe, ``Areion.NoWrap.io_permissions,
      ``Areion.NoWrap.execute_agrees, ``Areion.NoWrap.bytes_correct, ``Areion.NoWrap.frame,
      ``Areion.Trace.reads_suffice, ``Areion.Trace.initialized,
      ``Areion.Trace.run_correct, ``Areion.Trace.noninterference,
      ``Areion.Contract.all_permitted, ``Areion.Contract.safe_execution] do
    let axioms ← collectAxioms decl
    unless axioms.all allowed.contains do
      throwError m!"{decl} uses unexpected axioms: {axioms}"
    logInfo m!"{decl} checked with {axioms}"
