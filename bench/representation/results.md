Mesure du 2026-12-16 — build `ReleaseFast` — Intel(R) Xeon(R) Processor @ 2.10GHz (2 coeurs). Reponses verifiees entre backends.

| Programme | Backend | N | Temps (s) | RSS (Mo) | RSS de base (Mo) | Octets / element | Reponse |
|---|---|---:|---:|---:|---:|---:|---|
| flags_u8 | natif QBE | 5,000,000 | 0.077 | 6.4 | 1.5 | 1.0 | 348513 |
| flags_u8 | MIR interp. | 300,000 | 0.321 | 64.2 | 15.8 | 169.1 | 25997 |
| flags_i64 | natif QBE | 5,000,000 | 0.150 | 39.8 | 1.5 | 8.0 | 348513 |
| flags_i64 | MIR interp. | 300,000 | 0.363 | 66.1 | 15.8 | 176.1 | 25997 |
| list_ints | natif QBE | 1,000,000 | 0.034 | 32.1 | 1.5 | 32.1 | 499999500000 (ok) |
| list_ints | MIR interp. | 200,000 | 0.191 | 47.7 | 15.5 | 168.4 | 19999900000 (ok) |
| tree_adt | natif QBE | 18 | 0.014 | 13.5 | 1.5 | 48.0 | 34359607296 |
| tree_adt | MIR interp. | 15 | 0.109 | 16.8 | 15.8 | 32.1 | 536854528 |
| fib_control | natif QBE | 32 | 0.020 | 1.6 | 1.6 | - | 2178309 |
| fib_control | MIR interp. | 25 | 0.116 | 15.5 | 15.5 | - | 75025 |

Mots alloues (cost-run, modele de cout A) :

| Programme | N | A (mots de 8 octets) | Mots / element | Profondeur de pile D (interp. MIR) |
|---|---:|---:|---:|---:|
| flags_u8 | 1000 | 0 | - | 1003 |
| flags_i64 | 1000 | 0 | - | 1003 |
| list_ints | 1000 | 2000 | 2.00 | 1002 |
| tree_adt | 8 | 1020 | 4.00 | 10 |
| fib_control | 15 | 0 | - | 16 |

`string_length` sur une chaine de 1 048 576 octets (sans en-tete de longueur) :

| Backend | Appels | Duree a vide (s) | Duree avec appels (s) | µs / appel |
|---|---:|---:|---:|---:|
| natif QBE | 20000 | 0.003 | 0.223 | 11.0 |
| MIR interp. | 10000 | 0.119 | 0.358 | 23.8 |
