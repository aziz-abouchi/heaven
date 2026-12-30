# Chapitre 45 — Premières preuves formelles du noyau Heaven

> **Statut : preuve mathématique sur un fragment explicitement délimité.**
> Les résultats ci-dessous concernent le calcul simplement typé (STLC)
> défini dans ce chapitre. Ils ne prouvent ni la soundness du noyau Zig
> actuel, ni la correction du calcul dépendant cubique complet visé.
>
> **[PROVED-MATH]** : démontré ici sous les définitions indiquées.
> **[TESTED]** : couvert par des tests exécutés.
> **[KERNEL-CHECKED]** : accepté par un noyau identifié pour son type exact.
> **[PENDING]** : obligation non démontrée. Ces statuts sont distincts.

## 45.1 Fragment formel

Types :
\[
 A,B ::= \mathsf{Nat} \mid A \to B.
\]
Termes en indices de De Bruijn :
\[
 t,u ::= \mathsf{var}(i) \mid \lambda_A.t \mid t\ u
       \mid 0 \mid \mathsf{succ}(t).
\]
Les contextes sont des listes de types. L'indice zéro désigne la liaison
la plus récente. Le jugement est noté \(\Gamma \vdash t:A\).

Règles de typage :
\[
\frac{\Gamma(i)=A}{\Gamma\vdash\mathsf{var}(i):A}
\qquad
\frac{A::\Gamma\vdash t:B}{\Gamma\vdash\lambda_A.t:A\to B}
\]
\[
\frac{\Gamma\vdash f:A\to B\quad\Gamma\vdash a:A}
     {\Gamma\vdash f\ a:B}
\qquad
\frac{}{\Gamma\vdash0:\mathsf{Nat}}
\qquad
\frac{\Gamma\vdash t:\mathsf{Nat}}
     {\Gamma\vdash\mathsf{succ}(t):\mathsf{Nat}}.
\]

La réduction est la fermeture par contexte de
\[
(\lambda_A.t)\ u\longrightarrow_\beta t[0:=u],
\]
où la substitution De Bruijn décale le terme substitué sous abstraction.
Les congruences autorisent la réduction dans la fonction, l'argument,
le corps d'une abstraction et le sous-terme de successeur.

## 45.2 Lemme de renaming et de décalage

**Lemme 45.1 [PROVED-MATH].** Soit \(\rho\) une application d'indices
qui préserve les types : pour tout indice \(i\), le type de la variable
\(i\) dans \(\Gamma\) est celui de \(\rho(i)\) dans \(\Delta\).
Si \(\Gamma\vdash t:A\), alors \(\Delta\vdash t[\rho]:A\).

**Preuve.** Par induction sur la dérivation de typage. Le cas Var est
exactement l'hypothèse de préservation des types par \(\rho\).
App applique les deux hypothèses d'induction puis la règle App.
Abs étend les deux contextes d'un même type et étend \(\rho\) en
envoyant l'indice zéro sur zéro et les indices suivants selon \(\rho\).
Zero est indépendant du contexte. Succ applique l'hypothèse d'induction.
Chaque constructeur est couvert. \(\square\)

Le décalage sous abstraction est le cas particulier du renaming qui
envoie l'indice zéro sur zéro et incrémente les indices libres au-dessus
du seuil. Il préserve donc le typage. Ce lemme doit être testé
indépendamment dans toute implémentation de shift.

## 45.3 Lemme de substitution

**Lemme 45.2 (Substitution) [PROVED-MATH].** Si
\[
 A::\Gamma\vdash t:B
 \qquad\text{et}\qquad
 \Gamma\vdash u:A,
\]
alors \(\Gamma\vdash t[0:=u]:B\).

**Preuve.** Par induction sur la dérivation de \(A::\Gamma\vdash t:B\).

- **Var zéro.** Le terme est la variable liée par la tête du contexte.
  La substitution produit \(u\), qui a le type \(A\) par hypothèse.
- **Var successeur.** La variable désigne une liaison de \(\Gamma\).
  La substitution retire la tête du contexte et décrémente l'indice ;
  la règle Var donne le type conservé.
- **App.** L'inversion de App fournit les deux prémisses typant la
  fonction et l'argument. Les deux hypothèses d'induction préservent
  leurs types ; App reconstruit le jugement.
- **Abs.** L'inversion de Abs fournit le typage du corps dans
  \(C::A::\Gamma\). On applique l'hypothèse d'induction dans
  \(C::\Gamma\), en substituant le terme décalé
  \(\uparrow^1_0(u)\). Le lemme 45.1 garantit que ce décalage
  conserve le type \(A\). La règle Abs conclut.
- **Zero.** La règle Zero est indépendante du contexte et conclut
  immédiatement le type Nat.
- **Succ.** L'hypothèse d'induction conserve le type Nat du sous-terme ;
  la règle Succ conclut.

Tous les constructeurs sont couverts. \(\square\)

## 45.4 Théorème de préservation

**Théorème 45.3 [PROVED-MATH].** Si \(\Gamma\vdash t:A\) et
\(t\to_\beta t'\), alors \(\Gamma\vdash t':A\).

**Preuve.** Par induction sur la dérivation de réduction.

- **β au sommet.** Pour \((\lambda_C.s)\ u\), l'inversion de App
  et Abs donne \(\Gamma\vdash u:C\) et
  \(C::\Gamma\vdash s:B\). Le lemme 45.2 donne
  \(\Gamma\vdash s[0:=u]:B\), le type du terme initial.
- **Réduction dans la fonction.** L'hypothèse d'induction préserve
  son type fonctionnel ; App reconstruit le type global.
- **Réduction dans l'argument.** L'hypothèse d'induction préserve
  le type de l'argument ; App reconstruit le type global.
- **Réduction sous abstraction.** L'hypothèse d'induction dans le
  contexte étendu préserve le type du corps ; Abs conclut.
- **Réduction sous successeur.** L'hypothèse d'induction préserve
  Nat ; Succ conclut.

Il n'existe pas d'autre règle de réduction dans ce fragment. \(\square\)

## 45.5 Forme canonique des fonctions

**Lemme 45.4 (Forme canonique).** Si
\(\varnothing\vdash v:A\to B\) et \(v\) est une valeur,
alors \(v=\lambda_C.t\) pour un type \(C\).

**Preuve.** Par inversion du jugement de typage sur les formes de valeurs.
Une abstraction est la seule valeur dont la règle de typage peut conclure
un type flèche. Zéro conclut Nat ; un successeur conclut Nat. Ces deux
dernières formes ne peuvent donc avoir un type flèche. \(\square\)

## 45.5 Théorème de progression

**Théorème 45.5 [PROVED-MATH].** Si \(\varnothing\vdash t:A\),
alors \(t\) est une valeur ou il existe \(t'\) tel que
\(t\to_\beta t'\).

Les valeurs sont les abstractions, zéro et les successeurs d'une valeur.
**Preuve.** Par induction sur le typage. Var est impossible dans le
contexte vide. Pour App, l'induction donne soit une réduction de la
fonction, soit une fonction valeur ; dans ce dernier cas, l'induction
sur l'argument donne une réduction, ou bien l'argument est une valeur.
Le lemme 45.4 impose alors que la fonction valeur soit une abstraction ; la β-règle s'applique.
Abs et Zero sont des valeurs ; Succ est une valeur si son argument
l'est et se réduit sinon. \(\square\)

## 45.6 Portée exacte

Ces preuves ne couvrent pas les effets, acteurs, continuations,
préemption, exceptions, primitives externes, QTT, univers dépendants,
inductifs généraux, conversion dépendante, chemins cubiques ou backends.
Elles ne démontrent pas la correction du code Zig. Le prototype séparé
`src/kernel/typechecker.zig` contient désormais une application Π dépendante
et une substitution De Bruijn avec comparaison structurelle conservative ;
il n'implémente pas encore la conversion définitionnelle générale et ne
constitue pas le noyau formel décrit par ce chapitre. Les tests bornés
associés doivent rester distingués des lemmes [PROVED-MATH] ci-dessus.
Ce chapitre établit un socle mathématique pour le fragment défini et des
obligations concrètes pour les opérations De Bruijn.

Programme de preuve du noyau Heaven :

1. **[PENDING]** Définir les univers, Π, Σ, inductifs, éliminateurs,
   substitution, conversion et règles cubiques sans ambiguïté.
2. **[PENDING]** Prouver renaming, weakening et substitution pour le
   calcul dépendant, annotations et dimensions comprises.
3. **[PENDING]** Prouver la correction des règles de formation et de
   typage, puis préservation et progression pour le fragment complet.
4. **[PENDING]** Établir cohérence, normalisation ou canonicité adaptée
   au calcul cubique retenu.
5. **[PENDING]** Mécaniser les définitions dans un assistant indépendant
   et prouver la correction des encodeurs reliant les représentations.
6. **[PENDING]** Construire un validateur minimal de certificats.
7. **[PENDING]** Prouver séparément la préservation sémantique de chaque
   passe Core → MIR → backend et documenter le TCB résiduel.

La cible reste un calcul dépendant cubique et computationnel. Aucune
règle UIP/K n'est introduite ; l'univalence ne doit pas être un axiome
opaque. Chemins, composition de Kan, Glue et HIT exigent une sémantique
effective avant toute revendication de preuve.

## 45.7 Registre des garanties

| Affirmation | Statut |
|---|---|
| Lemmes 45.1, 45.2 et 45.4, ainsi que théorèmes 45.3 et 45.5 pour ce STLC | **[PROVED-MATH]** |
| Régressions De Bruijn du dépôt | **[TESTED]**, selon CI |
| Soundness du noyau Zig actuel | **[PENDING]** |
| Correction du noyau dépendant cubique complet | **[PENDING]** |
| Correction de toute la chaîne de compilation | **[PENDING]** |
| Terme accepté par un noyau pour son type exact | **[KERNEL-CHECKED]**, périmètre du noyau seulement |

Une preuve sur papier, une preuve mécanisée, un test et une validation
de certificat sont quatre objets différents. Les livres doivent
conserver cette distinction dans chaque chapitre et tableau de statut.

## 45.8 Références

- Benjamin C. Pierce, *Types and Programming Languages*, chapitres 8–10.
- Robert Harper, *Practical Foundations for Programming Languages*.
- The Univalent Foundations Program, *Homotopy Type Theory*.
- Travaux sur Cubical Type Theory et Cubical Agda.
- Xavier Leroy, travaux sur la vérification formelle de CompCert.
