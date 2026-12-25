// ═══════════════════════════════════════════════════════════
// Heaven Kernel — point d'entrée canonique
//
// Deux représentations cohabitent :
//   • peano.zig  : prototype de noyau Nat/Eq à indices u32, vérifiable
//                  isolément. Aucun chemin complet .hvn → terme → certificat
//                  n'est actuellement actif.
//   • ast.zig & co : prototypes CIC expérimentaux ; les quotients, la
//                  proof irrelevance et l'intégration frontend ne sont pas
//                  complets et ne constituent pas le noyau de confiance.
//
// Surface de confiance Peano : TermPool + initNatAxioms + verify.
// Les modules CIC ci-dessous restent expérimentaux et ne certifient pas de preuves.
// ═══════════════════════════════════════════════════════════
const peano = @import("peano.zig");
pub const ast = @import("ast.zig");
pub const typechecker = @import("typechecker.zig");
pub const conversion = @import("conversion.zig");
pub const transform = @import("transform.zig");
// DÉSACTIVÉ — strategy.zig référençait tta.zig/kb.zig inexistants...
// pub const strategy = @import("strategy.zig");

// ─── Ré-export du kernel Peano (API historique, consommée par proof_core) ───
pub const TermPool = peano.TermPool;
pub const Term = peano.Term;
pub const TermTag = peano.TermTag;
pub const Context = peano.Context;
pub const KernelError = peano.KernelError;

// Only the checked verifier is exposed through the façade. Raw eval,
// inference, conversion and structural-shape checks remain implementation
// details and must not be used as certificate acceptance APIs.
pub const verify = peano.verify;
pub const initNatAxioms = peano.initNatAxioms;

// ─── API CIC (nouvelle génération) ───
pub const CIC = struct {
    pub const TypeChecker = typechecker.TypeChecker;
    pub const Conversion = conversion.Conversion;
    pub const termsStructurallyEqual = ast.termsStructurallyEqual;
};
