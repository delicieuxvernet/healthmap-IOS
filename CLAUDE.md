# CLAUDE.md — HealthMap iOS (SwiftUI)

> **Ce fichier est la mémoire long terme du projet iOS.**
> À lire intégralement au début de CHAQUE session avant d'écrire la moindre ligne de code.
> Dernière mise à jour : 16 décembre 2026 (DA Aube)

> ## 🎯 CE REPO EST LE SEUL PRODUIT
>
> **Kiwio est une app iOS, et rien d'autre.** Le repo web
> (`Desktop\Claude\Healthmap\code`) est un **brouillon abandonné** : on n'y
> touche plus que le dossier `supabase/` (backend partagé). Décision d'Arthur,
> 19 juillet 2026 : « oublie à tout jamais le site web […] on bosse seulement
> sur l'appli ».
>
> ⚠️ Une maquette jointe en `.html` est un **format de présentation d'écran**
> (cf. méthode globale d'Arthur), **pas** une cible web : elle se porte en
> SwiftUI dans ce repo.

---

## 🚨 LIRE EN PREMIER : sources de vérité

L'architecture canonique de HealthMap (web + iOS) vit dans le **vault Obsidian** :

📂 **`C:\Users\stana\Desktop\Claude\Obsidian\Healthmap\`**

- Point d'entrée : **`00 — README.md`** (MOC qui indexe tout)
- Lecture **à la demande** selon la tâche (jamais tout charger d'un coup)
- Heuristique pour iOS :
  - Question architecture iOS → `02 — Architecture/Frontend iOS (SwiftUI).md`
  - Question backend partagé / Edge Functions → `02 — Architecture/Edge Functions.md` + `Backend Supabase.md`
  - Question DB / schéma → `03 — Base de données/Schéma relationnel.md`
  - Question scoring / red flags → `05 — IA & Algorithmes/Calcul des scores (health.js).md` + `Red flags détection.md` (mirror exact à respecter)
  - Question décision archi → `07 — Décisions (ADR)/`

**Pour les règles de code partagées** (déterminisme scores, RGPD, conventions), voir aussi :
- `C:\Users\stana\Desktop\Claude\Healthmap\code\CLAUDE.md` (CLAUDE.md du repo web)

**Setup local Xcode** : voir `README-SETUP.md` à côté de ce fichier.

---

## 1. Projet en bref

**HealthMap iOS** — app native SwiftUI (iOS 17+), miroir mobile de https://www.healthmap.fr.

- **Auth** : **Supabase Auth natif** depuis le 7 juin 2026 (email/password + Sign in with
  Apple + Google OAuth). **Clerk est entièrement retiré d'iOS** (le web reste sur Clerk ;
  les Edge Functions acceptent les deux via dual-auth). Le trigger DB `handle_new_user`
  crée la ligne `profiles` à chaque signup — le client ne fait QUE des UPDATE sur profiles.
- Backend DB + Edge Functions : **partagé avec le web** (Supabase `eu-west-1`,
  project `ftwfxdfkghkemnpwtzlu`). Session Supabase standard (Keychain + auto-refresh),
  RLS dual-système : `current_user_id()` matche `auth_user_id = auth.uid()` (iOS) OU
  `clerk_id = jwt sub` (web).
- Subscriptions : **RevenueCat** (StoreKit 2 — pas Stripe sur iOS)
- Architecture : **MVVM + DI** via `ServiceContainer`
- Bundle : `fr.healthmap.app`

### Règle d'or unique

> **Les calculs (BMI, BMR, TDEE, scores nutriments, red flags) doivent rester un MIRROR EXACT de `health.js` côté web.**
>
> Toute évolution d'une formule côté web doit être répercutée immédiatement dans `Core/HealthCalculator.swift`, `Core/RedFlagDetector.swift`, `Core/NutrientData.swift`. Sinon, divergence iOS/web → bugs invisibles.

> **Exception assumée (2026-07-05)** : dès que `profile.groceries` (caddie "Faites vos
> courses") n'est pas vide, `HealthCalculator.calculateHealthScore`/`analyzeNutrientScores`
> bifurquent entièrement vers `NutrientEngine` (moteur de score iOS-only, sans équivalent
> dans `health.js`). Pour ce sous-ensemble de profils, iOS N'EST PAS un mirror du web —
> décision produit : le web est déprioritisé (MVP abandonné), pas de portage prévu.
> Ne pas essayer de faire converger `NutrientEngine` vers `health.js` sans un nouvel
> arbitrage explicite.

---

## 2. ⚠️ Règles absolues immuables

### 2.1 — Code & calculs
1. **`HealthCalculator.swift` = miroir de `health.js`**. Pas de logique calcul propre à iOS.
   Depuis le 20 septembre 2026, l'arithmétique des **scores d'apports** vit dans
   `Core/NutrientLedger.swift` (`registreApports`) : chaque pénalité ou bonus y porte son
   libellé et sa section du questionnaire, et `analyzeNutrientScores` n'en est plus que la
   projection (`.mapValues(\.score)`). **Toute nouvelle pénalité s'écrit dans le registre, avec
   Le moteur « caddie » (`NutrientEngine`) a son registre à lui, `Core/NutrientEngineLedger.swift` : c'est un MIROIR de `applyNonFoodModifiers`, verrouillé par `NutrientEngineLedgerTests` (aucun point sans nom). Une pénalité ajoutée au moteur s'ajoute AUSSI, nommée, dans ce fichier.
   son libellé** — c'est lui qui alimente l'anneau de cause et la cascade de l'onglet
   Compléments. Le bloc partagé `NutrientEngine.applyMedicalHistoryPenalties` y est exécuté tel
   quel (jamais recopié). `CrossRepoParityTests` reste l'oracle de parité avec le web.
2. **`NutrientData.swift` = source canonique** des labels/emojis nutriments (jamais l'IA).
3. **`AIAnalysisService` doit utiliser `temperature=0`** côté Edge Function (déjà géré server-side, mais ne pas paramétrer autrement).
4. **Circuit breaker actif** sur `AIAnalysisService` (3 fails → open 5 min). Ne pas le désactiver.

### 2.2 — Sécurité
5. **Aucune clé API hardcodée**. Tout via `Config.xcconfig` (gitignored) lu par `AppConfig.swift`.
   Les clés critiques : `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `REVENUECAT_API_KEY`, `SENTRY_DSN`.
6. **SSL pinning placeholders** dans `SSLPinningService.swift` → **À remplacer par les vrais hashes SPKI SHA-256 avant prod**.
7. **PII strippée** par Sentry `beforeSend` callback. Ne jamais logger email/UUID en clair.
8. **Supabase Auth = single source of truth pour l'auth iOS** (depuis le 7 juin 2026).
   Ne JAMAIS réintroduire Clerk côté iOS. Tout passe par `AuthService` (supabase.auth).
   Les écritures `profiles` côté client sont des **UPDATE uniquement** (jamais insert/upsert :
   la policy RLS d'INSERT exige `auth_user_id`/`clerk_id` et la ligne est créée par le
   trigger `handle_new_user` — un upsert client est rejeté 403, bug questionnaire du 9 juin).

### 2.3 — UX / branding
> **Lire `DESIGN-PAGES.md` (racine du repo) AVANT tout ajustement UX/UI — c'est la
> source de vérité de la structure de chaque écran.**

8. **DA « Aube » (16 déc. 2026, remplace l'ancienne règle « fond neutre, cartes sans ombre, vert réservé à l'interactif »).** Tokens dans `KiwiDS.swift` (préfixe `ds`) et `KiwiVerre.swift`, jamais de couleur écrite en dur dans une vue. Fond chaud `#FFF8F0` + halos `#FFEBC2`/`#FFD9D0`, encre `#2B1D16`, accent orange (dégradé, texte `dsAccent`), cartes de verre rayon 24 avec ombre chaude, vert réservé à « objectif atteint » (logo et mascotte restent verts). Détail et écarts WCAG : `docs/agent/DA-AUBE.md`. Pas de règle d'absolu inventée — demander au user avant de proposer une nouvelle teinte.
9. **Touch targets ≥ 44×44 pt** (HIG Apple).
10. **Appui : scale 0.96** via `.dsPress` (refonte, `KiwiEchelle.appui`, ressort `kiwiVif` — maquette « Motion » du 1er octobre 2026) ; `.healthMapPressed` (historique) reste à 0.97. Les ressorts et les échelles se lisent dans `KiwiMotion.swift` : on consomme, on n'invente pas de courbe.
11. **Dynamic Type : plancher `.large`, sans plafond global** (accessibilité du 9 oct. 2026 ; plancher rétabli le 10 oct. à la demande d'Arthur, pour que l'app ne rapetisse pas chez qui règle iOS en petit texte). Un texte en taille de maquette passe par `.dsPolice(15, .semibold)` (`KiwiDS.swift`, `@ScaledMetric`) : rendu identique à la taille par défaut, il grossit ensuite. `.font(.system(size:))` reste réservé aux icônes et aux chiffres logés dans une forme de taille fixe (anneau, pastille). Un plafond local se justifie en commentaire (barre d'onglets : taille d'iOS, `...large`, et loupe de grand contenu au-delà ; bulle de dictée : `accessibility1` ; gros chiffres décoratifs du Récap : `accessibility2`). Aux tailles d'accessibilité, ce qui est côte à côte passe en colonne avec `DSLigneOuColonne` (`KiwiDS.swift`).
12. **Reduce-motion respecté** sur toute animation (`@Environment(\.accessibilityReduceMotion)`).

### 2.4 — RGPD & App Store
13. **Edge Functions `delete-user` (Art. 17) + `export-user-data` (Art. 20)** déjà déployées côté Supabase. Boutons UI à câbler dans `ProfileView.swift`.
14. **Sign in with Apple** : capability à activer dans Xcode + entitlements (App Store guideline 4.8).
15. **NSCameraUsageDescription** dans Info.plist (scan repas, code-barres). **Pas de NSPhotoLibraryUsageDescription** :
    la galerie passe par `PhotosPicker`, qui n'en demande pas (retirée le 9 oct. 2026, audit de conformité).
    Toute donnée nouvellement envoyée au serveur se déclare dans `PrivacyInfo.xcprivacy` (app) — les widgets ont le leur.

### 2.5 — Lifecycle
16. **Session refresh 10 min** (matche le web) via `AuthViewModel`.
17. **Offline queue** (`OfflineQueueService`) doit drainer au reconnect. Ne pas court-circuiter.
18. **Draft questionnaire** persisté `UserDefaults['healthmap_questionnaire_draft']` schema v2 (userId-scoped). Cleared au sign out via `clearLocalCaches()`.

---

## 3. Architecture (résumé)

```
HealthMap/
├── App/                  → @main (SupabaseService), ContentView, AppDelegate (APNs)
├── Core/                 → AppConfig, ServiceContainer, HealthCalculator, NutrientData,
│                          RedFlagDetector, AuthTypes (HMSession/HMUser/HMAuthChangeEvent shims)
├── Models/               → UserProfile, AIAnalysis (v7), Nutrient, RedFlag, Supplements
├── Services/ (29)        → AuthService (Supabase Auth), ProfileResolver, Supabase,
│                          Database, AIAnalysis, Subscription (RevenueCat),
│                          Network, Offline, SSL pinning, Toast, Haptic, Analytics, Push
├── ViewModels/           → @MainActor, AuthVM, DashboardVM, QuestionnaireVM, etc.
├── Views/ (35)           → Auth, Onboarding, Questionnaire, Dashboard, Checkin, MealScan,
│                          Recommendations, Supplements, Profile, Paywall, Shared
├── Utilities/            → Color+Theme, ThemeConstants, Accessibility, AppleSignInNonce, AppLogger
└── Resources/            → Info.plist, Config.xcconfig.example, Assets.xcassets
```

### 3.1 — Architecture auth (depuis 7 juin 2026)

```
SwiftUI (AuthView, ProfileView...)
    ↓
AuthViewModel (@MainActor, publishes HMUser?/HMSession?)
    ↓
AuthService (Supabase Auth, singleton)
    ├─ supabase.auth.signUp / signIn          ← email+password (meta first_name)
    ├─ supabase.auth.signInWithIdToken        ← Sign in with Apple (idToken+nonce)
    ├─ supabase.auth.authStateChanges         → HMAuthChangeEvent
    └─ ProfileResolver (typealias ClerkProfileResolver)
           └─ SELECT profiles.id WHERE auth_user_id = auth.uid()
              (retries 200/500/1000ms — la ligne est créée par le trigger
               `handle_new_user` côté DB au signup, jamais par le client)

SupabaseClient standard (Keychain persistence + auto refresh token)
    └─ RLS via current_user_id() : auth_user_id = auth.uid() (iOS)
                                   OU clerk_id = jwt sub (web, inchangé)
```

**Règle invariante** : `HMUser.id` est un `UUID` = `profiles.id`, PAS `auth.users.id`
(`auth_user_id`). Les call-sites qui font `.eq("id", value: userId)` fonctionnent tel
quel — c'est pour ça qu'on a `ProfileResolver`. Écritures profiles = UPDATE only.

→ Détail complet dans `Obsidian/Healthmap/02 — Architecture/Frontend iOS (SwiftUI).md`.

---

## 4. Mismatchs connus à résoudre

(Identifiés lors de l'audit du 18 avril 2026, documentés dans le vault)

1. ~~`verify-receipt` Edge Function inexistante~~ — **RÉSOLU** : déployée (v3, dual-auth
   Supabase + Clerk) le 8 juin 2026.

2. ~~`analytics_events` schéma divergent~~ — **RÉSOLU le 9 juin 2026** : `AnalyticsService`
   et `AnalyticsEventPayload` écrivent désormais `event_name`/`properties`/`occurred_at`
   (app_version + environment dans `properties`). Événements anonymes (user_id nil) → PostHog
   uniquement (la RLS `events_self_insert` exige `user_id = current_user_id()`).

3. ~~Colonnes `questionnaire_data_encrypted` / `ai_analysis_encrypted`~~ — **RÉSOLU le 10 juin 2026** :
   les SELECT de ces colonnes inexistantes répondaient 400 à chaque lecture (cache bilan
   illisible). Code de transit encryption retiré (DatabaseService + SecureStorageService) ;
   `loadQuestionnaireData`/`loadAIAnalysis` ne lisent plus que les colonnes réelles.

---

## 5. Règle de mise à jour de la doc

À la fin d'une session de modifs structurelles iOS, **mettre à jour le vault Obsidian** :
- Nouveau service / view majeure → MAJ `02 — Architecture/Frontend iOS (SwiftUI).md`
- Nouvelle décision archi iOS → nouvelle ADR dans `07 — Décisions (ADR)/`
- Changement qui invalide une affirmation existante → patcher la note + bumper `updated:` dans le frontmatter

PAS de MAJ pour bug fix trivial / refactor cosmétique.

À la fin de la session, indiquer dans le résumé : *"J'ai mis à jour N notes du vault : X, Y."*

---

## 6. Comptes test (mêmes que le web)

| Email | Password | Persona |
|---|---|---|
| `audit-a@test.com` | `AuditA123!` | Thomas, 28 ans, sportif omnivore |
| `audit-b@test.com` | `AuditB123!` | Léa, 35 ans, végétarienne, règles abondantes |
| `audit-c@test.com` | `AuditC123!` | René, 67 ans, fumeur PPI+metformin |

Tester avec ces 3 profils après tout changement fonctionnel.

---

## 7. Documents annexes

- **`README-SETUP.md`** (à côté de ce fichier) — Setup Xcode + RevenueCat + Sign in with Apple
- **Vault Obsidian** `C:\Users\stana\Desktop\Claude\Obsidian\Healthmap\` — Architecture canonique
- **`Healthmap/code/CLAUDE.md`** — Règles partagées (web)
