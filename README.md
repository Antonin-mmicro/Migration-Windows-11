# Script de mise à niveau Windows 11 (24H2)

Script PowerShell permettant d'**automatiser la mise à niveau vers Windows 11 24H2** via Windows Update, en configurant le ciblage, en débloquant les mises à jour et en surveillant l'avancement jusqu'au redémarrage.

Le script combine :
- La configuration du **ciblage Windows Update** via le registre
- Le déclenchement du téléchargement et de l'installation via **USOClient**
- Une **boucle de surveillance** avec détection automatique de la disponibilité au redémarrage

---

## ✨ Fonctionnalités

- Vérification de la version actuelle de Windows (évite une exécution inutile)
- Vérification de l'espace disque disponible (minimum 10 Go)
- Configuration automatique du ciblage **Windows 11 24H2** via les clés de registre
- Déblocage de Windows Update (suppression des pauses éventuelles)
- Acceptation automatique du **EULA** de la Feature Update
- Déclenchement du téléchargement et de l'installation via **USOClient**
- Surveillance continue de l'avancement :
  - Taille du dossier `$WINDOWS.~BT`
  - Processus actifs (`SetupHost`, `TiWorker`, `TrustedInstaller`, etc.)
  - Statut Windows Update (téléchargement, installation)
- Détection intelligente de la **disponibilité au redémarrage** :
  - Clés de registre `RebootRequired` / `RebootPending`
  - Présence du dossier `$WINDOWS.~BT` et de `SafeOS`
  - Analyse du fichier `setupact.log` (phase Finalize)
  - Vérification de la clé `MoSetup`
- Journalisation complète dans un fichier de log horodaté

---

## 🖥️ Déroulement

Le script suit 5 étapes principales :

- **Vérification préalable**
  Contrôle la version actuelle de Windows et l'espace disque disponible

- **Configuration du ciblage**
  Écrit les clés de registre nécessaires pour cibler Windows 11 24H2 via Windows Update

- **Déblocage de Windows Update**
  Démarre le service `wuauserv` et supprime les éventuelles pauses configurées

- **Déclenchement de la mise à jour**
  Lance le scan, le téléchargement et l'installation via `USOClient.exe`

- **Surveillance**
  Boucle de polling (toutes les 2 minutes, timeout de 4 heures) jusqu'à ce que la mise à niveau soit prête pour le redémarrage

---

## 🚀 Utilisation

### 1. Lancer le script

⚠️ **Le script doit être exécuté en tant qu'administrateur**

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\Upgrade_Win11.ps1
```

Sans les droits administrateur :
- les modifications du registre échoueront
- les commandes USOClient ne s'exécuteront pas
- la mise à jour ne sera pas déclenchée

---

### 2. Surveillance automatique

Une fois lancé, le script surveille automatiquement l'avancement :

1. Il interroge Windows Update et les processus actifs toutes les **120 secondes**
2. Il relance `USOClient StartInstall` toutes les **10 itérations** en guise de rappel
3. Il journalise les changements d'état dans le fichier de log

✅ Aucune intervention manuelle n'est nécessaire pendant la surveillance.

---

### 3. Résultats possibles

| Code de sortie | Signification |
|:-:|---|
| `0` | Succès — la machine est déjà à jour **ou** la mise à niveau est prête pour le redémarrage |
| `1` | Échec — espace disque insuffisant **ou** timeout atteint sans que la mise à niveau soit prête |

---

## ⚠️ Prérequis

- Windows 10 ou Windows 11 (build inférieur à 23H2)
- Droits administrateur
- Accès à Internet (téléchargement de la mise à jour via Windows Update)
- Espace disque libre minimum : **10 Go**
- Machine éligible à Windows 11 :
  - TPM 2.0
  - Secure Boot
  - Processeur compatible

---

## 📂 Structure du projet

```
.
├── Upgrade_Win11.ps1
└── C:\ProgramData\_Windows_Upgrade\
    └── logs\
        └── upgrade_YYYYMMDD_HHmmss.log
```

Le dossier de logs est créé automatiquement à la première exécution.

---

## ⚙️ Configuration

Les paramètres sont définis en début de script :

| Variable | Valeur par défaut | Description |
|---|---|---|
| `$TargetVersion` | `24H2` | Version cible de Windows 11 |
| `$BaseDir` | `C:\ProgramData\_Windows_Upgrade` | Dossier de travail |
| `$TimeoutHours` | `4` | Durée maximale de surveillance (en heures) |
| `$PollIntervalSec` | `120` | Intervalle entre chaque vérification (en secondes) |

---

## 🔐 Sécurité & avertissements

⚠️ Ce script **modifie des clés de registre liées à Windows Update** et **désactive les safeguards Microsoft**.

- La clé `DisableWUfBSafeguards` contourne les blocages de compatibilité Microsoft
- Le comportement de Windows Update est altéré par les clés de ciblage
- Peut cesser de fonctionner après une mise à jour de politique Microsoft
- Le script ne déclenche **pas** le redémarrage automatiquement

L'utilisation se fait **à vos propres risques**.

---

## 🧠 Détails techniques

- Script PowerShell 5.1+
- Interaction avec le registre Windows (`HKLM`)
- Utilisation de l'objet COM `Microsoft.Update.Session` pour interroger Windows Update
- Analyse des logs de setup (`setupact.log`) pour détecter la phase de finalisation
- Détection de l'état de redémarrage via les clés `RebootRequired` et `RebootPending`
- Surveillance des processus système liés à la mise à jour

---

## 📜 Licence

Projet fourni **tel quel**, sans garantie.

Utilisation libre à des fins personnelles ou éducatives.

---

## 🧨 Disclaimer

Ce logiciel modifie le comportement interne de Windows Update.

L'auteur ne pourra être tenu responsable :
- d'une instabilité système
- d'une perte de configuration
- d'un dysfonctionnement après mise à jour Windows
- d'une mise à niveau incomplète ou corrompue