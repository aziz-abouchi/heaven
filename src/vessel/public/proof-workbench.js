/* Heaven Studio proof workspace.
 * This view explains only evidence returned by the local proof engine.
 * It never constructs a proof term or promotes non-kernel outcomes.
 */
(() => {
  'use strict';
  const panel = document.getElementById('proof-workbench');
  const statusEl = document.getElementById('proof-status');
  const claimEl = document.getElementById('proof-claim');
  const explanationEl = document.getElementById('proof-explanation');
  const intuitionEl = document.getElementById('proof-intuition');
  const scopeEl = document.getElementById('proof-scope');
  const formalEl = document.getElementById('proof-formal-result');
  const limitsEl = document.getElementById('proof-formal-limits');
  const sourceEl = document.getElementById('proof-source');
  const provenanceEl = document.getElementById('proof-provenance');
  const views = {
    understand: document.getElementById('proof-view-understand'),
    formal: document.getElementById('proof-view-formal'),
    source: document.getElementById('proof-view-source')
  };
  const labels = {
    pending: 'Verification en cours...',
    kernel_certified: 'Certifie par le noyau',
    solved: 'Objectifs resolus (non certifies)',
    canonically_equivalent: 'Equivalence canonique',
    axiom: 'Axiome / hypothese',
    trusted: 'Source de confiance externe',
    unclassified: 'Resultat non classe',
    rejected: 'Rejete',
    unknown: 'Statut non structure',
    stale: 'Resultat obsolete',
    timeout: 'Aucune reponse'
  };
  let activeRequest = null;
  let timeoutHandle = null;
  let stale = false;

  function setStatus(state) {
    statusEl.textContent = labels[state] || labels.unknown;
    statusEl.dataset.state =
      state === 'kernel_certified' ? 'verified' :
      state === 'rejected' || state === 'stale' || state === 'timeout' ? 'failed' :
      state === 'axiom' || state === 'trusted' || state === 'solved' ||
      state === 'canonically_equivalent' || state === 'unclassified' ? 'warning' : 'idle';
  }

  function selectTab(name) {
    Object.keys(views).forEach(key => {
      views[key].hidden = key !== name;
      const button = panel.querySelector('[data-proof-tab="' + key + '"]');
      if (button) button.setAttribute('aria-selected', String(key === name));
    });
  }

  function explain(state) {
    switch (state) {
      case 'kernel_certified':
        return 'Le moteur Heaven rapporte que le terme de preuve correspondant a ete accepte par le noyau de verification. Cela certifie cette proposition dans le contexte verifie, pas la totalite du programme.';
      case 'solved':
        return 'Les objectifs de la session tactique sont resolus, mais ce statut ne constitue pas une certification du noyau. La preuve reste a verifier formellement.';
      case 'canonically_equivalent':
        return 'Les expressions sont reconnues comme canoniquement equivalentes. Ce resultat n est pas une preuve certifiee par le noyau.';
      case 'axiom':
        return 'Ce resultat depend d un axiome : il s agit d une hypothese admise, pas d une preuve derivee.';
      case 'trusted':
        return 'Ce resultat repose sur une source de confiance externe. Le noyau Heaven ne l a pas certifie comme preuve.';
      case 'unclassified':
        return 'Le moteur a retourne un resultat operationnel, mais son niveau de preuve ne peut pas etre classe comme certification du noyau.';
      case 'rejected':
        return 'Le moteur a rejete cette tentative. Consultez le resultat formel pour connaitre le message exact.';
      case 'stale':
        return 'Le code a change depuis cette tentative. Le resultat ne doit plus etre utilise pour decrire la version actuelle du code.';
      case 'timeout':
        return 'Aucune reponse du REPL n a ete recue dans le delai imparti. Aucun resultat positif ne peut etre conclu.';
      case 'pending':
        return 'La declaration du theoreme et la tentative de preuve sont envoyees au moteur Heaven. Aucun resultat n est encore disponible.';
      default:
        return 'Le moteur n a pas fourni de statut structure. Le texte brut est conserve, sans inference de certification.';
    }
  }

  function explainClaim(statement) {
    const universal = statement.match(/^forall\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)\.\s*(.+)$/);
    if (universal) {
      const variable = universal[1];
      const type = universal[2];
      const body = universal[3];
      const equality = body.indexOf(' = ');
      if (equality >= 0) {
        const left = body.slice(0, equality).trim();
        const right = body.slice(equality + 3).trim();
        return 'Quel que soit ' + variable + ', qui est une valeur de type ' + type + ', ' + left + ' doit produire la meme valeur que ' + right + '. La proposition porte sur toutes les valeurs possibles, pas seulement sur quelques exemples.';
      }
      return 'Pour toute valeur ' + variable + ' de type ' + type + ', la propriete suivante doit etre vraie : ' + body + '.';
    }
    const existential = statement.match(/^exists\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)\.\s*(.+)$/);
    if (existential) {
      return 'La proposition affirme qu il existe au moins une valeur ' + existential[1] + ' de type ' + existential[2] + ' pour laquelle la propriete suivante est vraie : ' + existential[3] + '.';
    }
    const equality = statement.indexOf(' = ');
    if (equality >= 0) {
      return 'La proposition affirme que les deux expressions ' + statement.slice(0, equality).trim() + ' et ' + statement.slice(equality + 3).trim() + ' ont la meme valeur.';
    }
    return 'Cette proposition formule une propriete a etablir. Sa structure logique depasse encore les formes que le vulgarisateur automatique sait traduire; l enonce formel ci-dessus reste la reference.';
  }

  function classify(resultText) {
    const match = resultText.match(/\[PROOF_STATUS:([a-z_]+)\]/);
    if (match) {
      const known = ['kernel_certified', 'solved', 'canonically_equivalent', 'axiom', 'trusted', 'unclassified', 'rejected'];
      return known.includes(match[1]) ? match[1] : 'unknown';
    }
    if (/all goals solved/i.test(resultText)) return 'solved';
    if (/proof failed|rejected|invalid proof/i.test(resultText)) return 'rejected';
    return 'unknown';
  }

  function begin(request) {
    if (!request || typeof request.requestId !== 'string' ||
        typeof request.theorem !== 'string' || typeof request.statement !== 'string' ||
        typeof request.source !== 'string' || !Array.isArray(request.commands)) return;
    if (timeoutHandle) clearTimeout(timeoutHandle);
    activeRequest = request;
    stale = false;
    panel.hidden = false;
    claimEl.textContent = request.theorem + ' : ' + request.statement;
    intuitionEl.textContent = explainClaim(request.statement);
    explanationEl.textContent = explain('pending');
    scopeEl.textContent = 'Les hypotheses et dependances detaillees ne sont pas encore exposees par le pont navigateur.';
    formalEl.textContent = 'En attente du REPL Heaven local...';
    limitsEl.textContent = 'Le pont actuel expose le texte de resultat, mais pas le terme de preuve, les hypotheses, la fermeture des dependances ni l identite du binaire kernel.';
    sourceEl.textContent = request.source;
    provenanceEl.textContent = 'Source soumise pour cette tentative. Toute modification ulterieure rendra ce resultat obsolete.';
    setStatus('pending');
    selectTab('understand');
    timeoutHandle = setTimeout(() => {
      if (!activeRequest || activeRequest.requestId !== request.requestId) return;
      setStatus('timeout');
      explanationEl.textContent = explain('timeout');
      formalEl.textContent = 'Aucune reponse associee recue du REPL.';
    }, 30000);
  }

  function complete(response) {
    if (!activeRequest || !response || response.requestId !== activeRequest.requestId) return;
    if (timeoutHandle) clearTimeout(timeoutHandle);
    const results = Array.isArray(response.results) ? response.results : [];
    const resultText = results.filter(value => typeof value === 'string').join('\n');
    const state = classify(resultText);
    formalEl.textContent = resultText || '(Le moteur n a retourne aucun resultat textuel.)';
    if (stale) {
      setStatus('stale');
      explanationEl.textContent = explain('stale');
      limitsEl.textContent = 'This result belongs to an earlier editor snapshot and is not evidence for the current source.';
      return;
    }
    setStatus(state);
    explanationEl.textContent = explain(state);
    if (state === 'kernel_certified') {
      scopeEl.textContent = 'Certification is limited to the exact proposition accepted by the kernel. Whole-program correctness, runtime behavior and unrelated properties are not implied.';
      limitsEl.textContent = 'The engine reports kernel certification. The browser bridge does not yet expose the proof term, assumptions, dependency closure or kernel build identity for independent inspection.';
    } else {
      scopeEl.textContent = 'No kernel-certified proof is established by this result.';
    }
    if (!resultText) selectTab('formal');
  }

  function fail(message) {
    panel.hidden = false;
    activeRequest = null;
    if (timeoutHandle) clearTimeout(timeoutHandle);
    setStatus('rejected');
    claimEl.textContent = 'Proof request could not be started';
    explanationEl.textContent = String(message || 'The proof request was not accepted.');
    formalEl.textContent = String(message || '');
    selectTab('understand');
  }

  function markStale() {
    if (!activeRequest || stale) return;
    stale = true;
    setStatus('stale');
    explanationEl.textContent = explain('stale');
    provenanceEl.textContent = 'Source modified after proof request. Rerun the proof to obtain evidence for the current snapshot.';
  }

  panel.querySelectorAll('[data-proof-tab]').forEach(button => {
    button.addEventListener('click', () => selectTab(button.dataset.proofTab));
  });
  document.getElementById('proof-close').addEventListener('click', () => {
    panel.hidden = true;
  });
  const editor = document.getElementById('editor');
  if (editor) editor.addEventListener('input', markStale);
  window.HeavenProofWorkbench = {begin, complete, fail};
})();
