# ianseo-nix

[I@nseo](https://ianseo.net), le logiciel de gestion de compétitions de tir à l'arc, packagé pour Nix.

Le flake télécharge l'archive officielle publiée sur ianseo.net (rien n'est redistribué ici) et fournit :

- `nix run` : lance Ianseo en local, sans rien installer sur la machine (MariaDB, PHP-FPM et Caddy dans un dossier de données) ;
- un module NixOS pour une installation permanente (MariaDB, PHP-FPM et nginx en services systemd).

## Lancer Ianseo sur un PC Linux

Prérequis : [Nix](https://nixos.org/download/) avec les flakes activés.

```sh
nix run github:JulienUsson/ianseo-nix
```

Au premier lancement, Ianseo est copié dans `~/.local/share/ianseo`, la base MariaDB est créée et les tables d'Ianseo sont importées. Ensuite :

- Ianseo est accessible sur http://localhost:8080/ ;
- l'adresse sur le réseau local est affichée, pour les tablettes Ianseo Scorekeeper et les écrans TV ;
- Ctrl+C arrête tout (base, PHP, serveur web).

Au premier accès, Ianseo demande d'accepter sa licence.

| Variable | Rôle | Par défaut |
| --- | --- | --- |
| `IANSEO_PORT` | Port HTTP | `8080` |
| `IANSEO_LISTEN` | Adresse d'écoute (`127.0.0.1` pour n'accepter que la machine locale) | `0.0.0.0` |
| `IANSEO_HOME` | Dossier des données | `~/.local/share/ianseo` |

Le dossier de données contient tout : `app/` (Ianseo et ses fichiers modifiables), `mysql/` (la base), `log/` (journaux de MariaDB, PHP et Caddy). Pour repartir de zéro, supprimer ce dossier. Pour sauvegarder, utiliser l'export de compétition d'Ianseo.

Ouvrir le port dans le pare-feu de la machine si des tablettes doivent s'y connecter.

## Installation permanente sur NixOS

```nix
{
  inputs.ianseo.url = "github:JulienUsson/ianseo-nix";

  outputs = { nixpkgs, ianseo, ... }: {
    nixosConfigurations.greffe = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        ianseo.nixosModules.default
        {
          services.ianseo = {
            enable = true;
            port = 80;
            openFirewall = true;
          };
        }
      ];
    };
  };
}
```

Le module active MariaDB (`services.mysql`), un pool PHP-FPM `ianseo` et un hôte virtuel nginx par défaut. Le service `ianseo-setup` copie Ianseo dans `/var/lib/ianseo/app`, crée la base et l'utilisateur MariaDB, importe les tables au premier démarrage et écrit `Common/config.inc.php`.

| Option | Rôle | Par défaut |
| --- | --- | --- |
| `services.ianseo.enable` | Active Ianseo | `false` |
| `services.ianseo.port` | Port HTTP | `80` |
| `services.ianseo.openFirewall` | Ouvre le port pour le réseau local | `false` |
| `services.ianseo.dataDir` | Dossier de données | `/var/lib/ianseo` |
| `services.ianseo.package` | Version d'Ianseo | celle du flake |
| `services.ianseo.phpPackage` | PHP avec les extensions d'Ianseo | celui du flake |

## Mises à jour

La version d'Ianseo est fixée dans `pkgs/ianseo.nix` (`version` et `hash` de l'archive). Pour passer à une nouvelle version publiée sur https://ianseo.net/Releases.php :

```sh
nix store prefetch-file --unpack https://ianseo.net/Release/Ianseo_AAAAMMJJ.zip
```

puis reporter la date et le hash dans `pkgs/ianseo.nix`. Au lancement suivant, les fichiers d'Ianseo sont recopiés dans le dossier de données (la configuration et la base sont conservées) et Ianseo met sa base à jour lui-même.

La mise à jour intégrée d'Ianseo (Modules ⇒ Update Ianseo) fonctionne aussi, puisque Ianseo tourne depuis une copie modifiable. Mais elle sera écrasée au prochain changement de version du flake.

## Licence

Ce dépôt (les fichiers Nix) est sous licence MIT.

Ianseo lui-même est distribué par ses auteurs sous la [Functional Source License 1.1, ALv2 Future License](https://fsl.software/) : usage libre sauf usage commercial concurrent, chaque version passant sous Apache 2.0 deux ans après sa publication. Il est donc marqué « non libre » pour Nix ; le flake l'autorise explicitement pour ce seul paquet.
