# MISSION UX — priorité d'Arthur (18/12/2026)

> À lire EN PREMIER à chaque passage, avant BACKLOG.md. Cette mission PRIME sur l'ordre des zones : elle change la façon de traiter chaque zone, elle ne la remplace pas.

## Ce qu'Arthur demande (ses mots, résumés)
Mettre à niveau la qualité des **boutons**, l'**ergonomie**, l'**affichage visuel** : un bouton « Dicter » beaucoup plus design, un Journal plus design, une saisie qui lève les freins, l'accessibilité. Penser à **ce qui bloque** aujourd'hui les utilisateurs, à **ce qui les empêche de revenir**, à **ce qu'ils attendent**. Les gens sont flemmards : il faut **faire les choses à leur place, les guider, deviner ce qu'ils pensent et veulent noter, pré-mâcher le travail**. C'est la réflexion attendue de l'agent, **chaque jour**.

## 1. Avant de coder : l'analyse friction (5 minutes, dans JOURNAL.md)
Pour la zone du jour, réponds par écrit, en une ligne chacune :
1. **Qu'est-ce qui bloque** un utilisateur ici (taps en trop, choix flous, champ vide, mur de zéros, texte à lire) ?
2. **Qu'est-ce qui l'empêche de revenir demain** (rien à faire, rien de nouveau, culpabilité, mur de cadenas Premium, pas de récompense) ?
3. **Qu'attend-il sans le dire** ? Qu'est-ce que l'app pourrait **deviner ou faire à sa place** (heure, repas d'hier, récents, habitudes) ?
Classe les 3 pires frictions. **Traite au moins la première dans la PR du jour**, en plus du visuel. Les autres vont dans BACKLOG.md.

## 2. Principes « pré-mâcher »
- **Deviner par le contexte** : l'heure donne le repas du moment ; hier donne « Comme hier ? » ; les récents et favoris passent devant.
- **Trois gestes à un toucher** : dicter, ajouter un récent, ajouter un verre d'eau. Tout le reste en deux touchers au plus.
- **Valeur par défaut sûre + correction en un toucher**, jamais un formulaire.
- **Jamais un mur de zéros** : un état vide propose l'action suivante, avec un seul bouton clair.
- **Jamais un mur de cadenas** : un seul rappel Premium par écran, pas une ligne verrouillée par nutriment.
- **Jamais de cul-de-sac** : après chaque action, l'app montre la suite logique et récompense (coche, jauge qui monte, série).
- **Les actions fréquentes sont visibles**, pas cachées derrière « Autres ».

## 3. Boutons et ergonomie
- Un seul bouton principal par écran : **grand (64 pt de haut au moins), matière Aube** (dégradé #FFB070 → #F2701F → #DD5A0B, reflet, halo discret), jamais un orange boueux ou sombre.
- Actions secondaires : verre clair, icône 3D ou SF Symbol cohérente, libellé court, zone d'au moins 44 pt.
- Retour au toucher : état pressé (`.dsPress`), léger retour haptique à l'ajout (`.sensoryFeedback`), ressort à l'apparition.
- Aucune action importante cachée dans un menu.

## 4. Accessibilité (à chaque PR)
VoiceOver (libellés, actions, ordre de lecture) · Dynamic Type jusqu'aux tailles d'accessibilité sans texte coupé · contraste 4,5:1 · Reduce Motion · jamais la couleur seule pour porter le sens.

## 5. Journal et Dicter : DIRECTION EN COURS DE VALIDATION PAR ARTHUR
Statut : **EN ATTENTE DE VALIDATION** (maquette montrée dans le chat le 18/12). Claude (poste d'Arthur) code cette refonte avec lui : **ne touche PAS à `JournalView.swift`, `JournalComponents.swift`, `MealScanView.swift` ni au bouton Dicter tant que ce statut n'est pas levé ici.** Traite les autres zones avec la mission ci-dessus.
Direction proposée : en-tête · pastilles Eau (+1 toucher) et Série · créneaux du jour (Petit-déj / Déjeuner / Dîner, celui du moment en avant) · question contextuelle · **bouton Dicter pleine largeur de 72 pt** · phrase d'exemple · **« Comme hier » : 2 suggestions à ajouter en un toucher** · rangée de 4 actions toujours visibles (Photo, Code-barres, Chercher, Écrire) · résumé d'énergie compact (anneau, kcal restantes, 4 mini-barres) · un seul rappel Premium pour les micronutriments.

## 6. Corrections à ton prompt (état au 18/12/2026, ces lignes PRIMENT)
- **TestFlight fonctionne.** L'accord Apple est signé ; les builds 903 à 925 sont traitées. Le blocage du §1f n'existe plus.
- **La version de l'app est 2.1.0** (`MARKETING_VERSION` dans `project.yml`). Ne la modifie JAMAIS, ni à la hausse ni à la baisse : TestFlight met en avant la version la plus haute, et c'est pour cela qu'Arthur n'a rien vu de tes changements entre le 16 et le 18/12 (ils étaient en 2.0.5, sous un ancien build 890 en 2.1.0).
- **Arthur n'a rien vu de visible** de tes PR #351 à #358 (de 9 à 232 lignes chacune). Un passage doit désormais **changer l'apparence d'un écran entier**, pas un détail. Vise des PR qui se voient du premier coup d'œil.
- Le workflow Screenshots t'est refusé (403) : ne bloque pas dessus. Dans ton compte rendu, liste les écrans dont tu voudrais voir les captures ; Claude les lancera depuis le poste d'Arthur.
