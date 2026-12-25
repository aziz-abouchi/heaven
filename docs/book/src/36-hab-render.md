# Hab Render — HTML par catamorphisme

> `html_render = cata alg` sur l'arbre de rendu Hab.

## Théorie

Tree = Leaf(String) | Node(Tag, List(Tree)).

Le renderer est un **catamorphisme** : fold récursif qui remonte
l'arbre avec une algèbre par constructeur.

    html_render (leaf text)         = text
    html_render (node tag children) = "<tag>" + concat(map html_render children) + "</tag>"

## Implémentation

    html_render (pair t p) =
      if (t == "leaf")
        p
        (string_concat "<" (string_concat t
          (string_concat ">" (string_concat
            (html_children p)
            (string_concat "</" (string_concat t ">"))))))

## Tests (3 outils)

- `tests/hab/render_basic.hvn` (4/4)
- `tests/hab/render_quickcheck.hvn` (3/3) : terminaison, identité leaf
- `tests/hab/render_smocker.hvn` (2/2) : ordre LIFO

## Limites de sécurité et d'intégration

Le renderer actuel concatène les chaînes du nœud et de ses enfants.
Il ne constitue pas encore un renderer HTML sûr : l'échappement du
texte, la validation des noms de tags et des attributs, ainsi que la
gestion des propriétés et événements DOM ne sont pas garanties par
cette fonction. Ne pas injecter directement des données non fiables
dans `html_render`.

Le runtime navigateur Hab consomme désormais récursivement le sous-ensemble
pris en charge et crée les éléments avec `document.createElement` ; les
feuilles sont insérées par `createTextNode`, sans interprétation HTML.
Les tags sont allowlistés. Les attributs, propriétés et événements
arbitraires ne sont pas encore pris en charge. Le raccordement complet
passe par les lots H1/H5 de `docs/spec/_hab_workbench.md`.

## Pièges

- λ 2-params ne parse pas (G.1)
- let-in en RHS de = (G.2)
- Définitions AVANT les tests (G.15)
