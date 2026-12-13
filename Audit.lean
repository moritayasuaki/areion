import Areion
import Lean

/-! Fail the check if a main result uses a proof hole, an unchecked
    computation, or an axiom outside Lean's usual logical foundations. -/
open Lean in
run_cmd do
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  for decl in [``Areion.program_correct, ``Areion.spec_inverse_forward,
      ``Areion.spec_forward_inverse, ``Areion.Safety.access_bounds,
      ``Areion.Safety.exact_coverage, ``Areion.Safety.distinct_registers,
      ``Areion.Safety.snapshot_result, ``Areion.Safety.unchanged_outside,
      ``Areion.Portable.wasm_correct, ``Areion.Portable.table_correct,
      ``Areion.Portable.t0_extract, ``Areion.Portable.gpu_correct,
      ``Areion.bytes_correct, ``Areion.bytes_unchanged_outside,
      ``Areion.Batch.index_fits, ``Areion.Batch.coverage,
      ``Areion.Batch.state_bounds, ``Areion.Batch.disjoint,
      ``Areion.Batch.constant_bounds] do
    let axioms ← collectAxioms decl
    unless axioms.all allowed.contains do
      throwError m!"{decl} uses unexpected axioms: {axioms}"
    logInfo m!"{decl} checked with {axioms}"
