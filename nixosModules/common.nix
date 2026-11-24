{ inputs, config, pkgs, lib, ... }: {
  imports = [
    inputs.nix-snapshotter.nixosModules.default
    inputs.niri.nixosModules.niri
    inputs.agenix.nixosModules.default
  ];

  options = with lib.types; {
    resources = lib.mkOption {
      type = submodule {
        options = {
          ram = lib.mkOption {
            type = int;
          };
          disk = lib.mkOption {
            type = str;
          };
        };
      };
    };
  };

  config = {

    home-manager.sharedModules = [ inputs.agenix.homeManagerModules.default ];

    age.secrets.proton-auth-user-pass.file = ../secrets/proton-auth-user-pass;
    age.secrets.proton-ca.file = ../secrets/proton-ca;
    age.secrets.proton-tls-crypt.file = ../secrets/proton-tls-crypt;

    disko.devices = {
      disk.${config.resources.disk} = {
        type = "disk";
        device = config.resources.disk;
        content = {
          type = "gpt";
          efiGptPartitionFirst = false;
          # preCreateHook = "sleep 3";
          partitions = {
            boot = {
              priority = 1;
              type = "EF00";
              size = "32M";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = null;
              };
              hybrid = {
                mbrPartitionType = "0x0c";
                mbrBootableFlag = false;
              };
            };
            ESP = {
              label = "boot";
              size = "500M";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [
                  "defaults"
                ];
              };
            };
            # root = {
            #   size = "100%";
            #   content = {
            #     type = "filesystem";
            #     format = "ext4";
            #     mountpoint = "/";
            #   };
            # };
            luks = {
              label = "luks";
              size = "100%";
              content = {
                type = "luks";
                name = "crypted";
                extraOpenArgs = [ ];
                settings = {
                  allowDiscards = true;
                };
                passwordFile = "/tmp/secret.key";
                content = {
                  type = "lvm_pv";
                  vg = "pool";
                };
              };
            };
          };
        };
      };
      lvm_vg = {
        pool = {
          type = "lvm_vg";
          lvs = {
            root = {
              size = "100%FREE";
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
                mountOptions = [
                  "defaults"
                  "noatime"
                  "nodiratime"
                ];
              };
            };
          };
        };
      };
    };

    boot = {
      extraSystemdUnitPaths = [ "/etc/systemd-mutable/system" ];

      # readOnlyNixStore = false;
      kernelParams = [
        "boot.shell_on_fail"
        "logo.nologo"
        # "preempt=full"
        "transparent_hugepage=always"
      ];
      kernelPackages = pkgs.linuxPackages_latest;
      loader = {
        systemd-boot.enable = true;
        efi.canTouchEfiVariables = true;
      };
      extraModulePackages = [ ];
      kernelModules = [ "dm-snapshot" ];
      initrd.kernelModules = [ "dm-snapshot" ];
      initrd.availableKernelModules = [ ];
      enableContainers = true;
      binfmt.emulatedSystems = [ "aarch64-linux" "riscv64-linux" ];
    };

    systemd.settings.Manager = {
      # DefaultTimeoutStartSec = 20;
      DefaultTimeoutStopSec = 20;
    };

    # services.harmonia.enable = true;
    # services.harmonia.signKeyPaths = [ "/var/lib/secrets/harmonia.secret" ];
    
    services.resolved.enable = true;

    services.nohang = {
      enable = true;
      # configPath = pkgs.writeText "nohang.conf" 
      #   ''

      #   ''
      # ;
    };

    services.fwupd.enable = true;

    services.openvpn.servers = {
      proton = {
        config = ''
          client
          dev tun
          proto udp

          remote 185.177.124.84 4569
          remote 185.177.124.84 80
          remote 185.177.124.84 1194
          remote 185.177.124.84 51820
          remote 185.177.124.84 5060

          remote-random
          resolv-retry infinite
          nobind

          cipher AES-256-GCM

          setenv CLIENT_CERT 0
          tun-mtu 1500
          mssfix 0
          persist-key
          persist-tun

          reneg-sec 0

          remote-cert-tls server
          auth-user-pass

          script-security 2

          ca ${config.age.secrets.proton-ca.path}
          tls-crypt ${config.age.secrets.proton-tls-crypt.path}
        '';
        authUserPass = config.age.secrets.proton-auth-user-pass.path;
        updateResolvConf = true;
        autoStart = false;
      };
    };

    services.grafana = {
      enable = true;
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = 3001;
          domain = "localhost";
          protocol = "http";
        };
        security = {
          secret_key = "test";
        };
      };
      provision = {
        datasources.settings = {
          apiVersion = 1;
          datasources = [
            {
              name = "prometheus";
              type = "prometheus";
              url = "http://127.0.0.1:9001";
            }
          ];
        };
      };
    };

    services.prometheus = {
      enable = true;
      port = 9001;
      exporters = {
        node = {
          enable = true;
          port = 9002;
          enabledCollectors = ["systemd"];
        };
        postgres = {
          # dataSourceName = "user=postgres dbname=postgres host=localhost sslmode=disable";
          dataSourceName = "user=postgres dbname=httpg host=10.250.1.2 sslmode=disable";
          extraFlags = ["--collector.stat_statements"];
          enable = true;
        };
      };
      scrapeConfigs = [
        {
          job_name = "nixos";
          static_configs = [{
            targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.node.port}" ];
          }];
        }
        {
          job_name = "postgres";
          static_configs = [{
            targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.postgres.port}" ];
          }];
        }
      ];
    };

    networking = {
      bridges.br0 = {};
      interfaces.br0.ipv4.addresses = [{
        address = "10.250.0.0";
        prefixLength = 16;
      }];
      # nameservers = [ "1.1.1.1" "8.8.8.8" ];
      useDHCP = true;
      enableIPv6 = true;
      firewall = {
        checkReversePath = false;
        trustedInterfaces = [ "docker0" ];
        enable = true;
        allowedTCPPorts = [ 80 443 22 8080 8081 6443 3000 ];
        allowedUDPPorts = [ 53 ];
        allowPing = true;
      };
    };

    time.timeZone = "Europe/Paris";

    i18n = {
      defaultLocale = "en_US.UTF-8";
      supportedLocales = ["en_US.UTF-8/UTF-8" "fr_FR.UTF-8/UTF-8"];
      extraLocaleSettings = {
        LC_MESSAGES = "en_US.UTF-8";
      };
    };

    console = {
      font = "${pkgs.terminus_font}/share/consolefonts/ter-132n.psf.gz";
      packages = with pkgs; [ terminus_font ];
    };

    fonts = {
      fontDir.enable = true;
      enableGhostscriptFonts = true;
      packages = with pkgs; [
        powerline-fonts
        powerline-symbols
        font-awesome
      ];
    };

    services = {
      ollama = {
        enable = false;
        package = pkgs.ollama-cuda;
        environmentVariables = {
          OLLAMA_CONTEXT_LENGTH = "32768";
        };
      };
      logrotate = {
        enable = true;
      };
      journald.settings.Journal = {
        MaxRetentionSec = "7day";
        RateLimitInterval= "10s";
        RateLimitBurst = 100000;
      };
      openssh = {
        enable = true;
        settings = {
          X11Forwarding = false;
          PermitRootLogin = "no";
          PasswordAuthentication = false;
        };
        listenAddresses = [
          {
            addr = "0.0.0.0";
            port = 22;
          }
        ];
      };
      pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };
      postgresql = {
        enable = true;
        package = pkgs.postgresql_18;
        extensions = with pkgs.postgresql18Packages; [
          wal2json
          pg_ivm
          pg_hint_plan
          # plv8
          pgvector
          pgsql-http
        ];
        authentication = pkgs.lib.mkForce ''
          local all      all               trust
          host  all      all   0.0.0.0/0   trust
          host  all      all   ::/0        trust
        '';
        settings = let
          ram = config.resources.ram * 0.75; ## @TODO use config.systemd.services.postgresql.serviceConfig.MemoryMax
        in rec {
          log_connections = true;
          log_statement = "all";
          logging_collector = true;
          log_disconnections = true;
          log_destination = lib.mkForce "syslog";
          log_line_prefix = "%m [%p] %q%u@%d (%a) %e: ";

          log_temp_files = 0;
          wal_level = "logical";
          #"auto_explain.log_nested_statements" = true;
          #"auto_explain.log_min_duration" = 0;
          shared_preload_libraries = "auto_explain,pg_hint_plan,pg_stat_statements";
          output_plugin_libraries = "wal2json";
          max_connections = 100;
          # shared_buffers = "${toString (builtins.ceil (ram / 4) / 1000 / 1000)} GB"; # 1/4th of RAM
          # work_mem = builtins.ceil ((ram / max_connections) / 4); # 1/4th of RAM / max_connections
          # effective_cache_size = builtins.ceil(ram * 0.75); # 75% of total RAM
          # effective_cache_size = "${toString (builtins.ceil (ram * 0.75) / 1000 / 1000)} GB"; # 1/4th of RAM
          maintenance_work_mem = "1GB";
          checkpoint_completion_target = 0.9;
          wal_buffers = "16MB";
          default_statistics_target = 100;
          random_page_cost = 1.1;
          effective_io_concurrency = 200;
          min_wal_size = "1GB";
          max_wal_size = "4GB";
          max_worker_processes = 6;
          max_parallel_workers_per_gather = 3;
          max_parallel_workers = 6;
          max_parallel_maintenance_workers = 3;
        };
      };
    };

    services.greetd = {
      enable = true;
      settings = {
        default_session = {
          command = "${pkgs.niri}/bin/niri-session";
          user = "florian";
        };
      };
    };

    services.nix-snapshotter = {
      enable = true;
      # setContainerdSnapshotter = true;
    };

    systemd.services.postgresql.serviceConfig = {
      # MemoryMax = builtins.ceil (config.resources.ram * 0.75);
    };

    virtualisation = {
      vmVariantWithDisko = {
        # virtualisation.fileSystems."/persist".neededForBoot = true;
        # virtualisation.fileSystems."/".encrypted.keyFile = "/tmp/secret.key";
      };
      containerd.enable = true;
      docker = {
        enable = true;
        #package = pkgs.unstable.docker;
        autoPrune.enable = true;
        enableOnBoot = true;
      };
    };

    security = {
      rtkit.enable = true;
      polkit.enable = true;
      sudo = {
        enable = true;
        wheelNeedsPassword = false;
      };
      wrappers.wshowkeys = {
        setuid = true;
        owner = "root";
        group = "root";
        source = "${pkgs.wshowkeys}/bin/wshowkeys";
      };
    };

    users = {
      mutableUsers = false;
      users.florian = {
        isNormalUser = true;
        extraGroups = [ "wheel" "docker" ];
        shell = pkgs.fish;
        uid = 1000;
        # mkpasswd -m sha-512 password
        hashedPassword = "$6$Qxe1C3WtH06$Tl9DzDcMqtuhASktIm.raH/cICBkcquiBYhB./ZhmC6S6IeBmT3uhIBX6dNNXa46GQJDt9hhHF1sCy25fAnfD.";
        openssh.authorizedKeys.keys = [
          "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDNFd+owyL4UYCZM9PqJnl2Z6SMeBQQmZdi09tXCTgzLxWL1LnLyB45GoDLSt9PWkcy8+Dhk3SU1JRI32rwXdpPSCGXYETLvrxGKyZ7ySxl+tdVcdOawOvb5MC3+258SDK8b2Fz0pDCZAUl8NYyDv27efO4m2JH27DWoCOMk3DezAk+itLzNeRh61LJd/9+H7ZvqyXDjSdS12GlfVGs4MFAALq5zZXX76dh4Xs21XC6IwZK7Dq8NE0WARJT8OL8IT+tTcs0qoQDNBd+eb4Llxe7pRcnM/Pd9Wo0ceKGdjfIiOKRaFN6Q7WzI+l+fVdHa4vFHQVxOOydmD2F0jVIzXoT"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICYjyOT9I0Tpr72BeMjQbq7aP0Pj+octMDI5yDnn/BKy"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHVRstEAtK+/Jg4z8MWUNWQi99CjJ6L96ZSVuoH1w0in"
        ];
      };
    };
    documentation = {
      man.enable = false;
    };
    programs = {
      nix-ld.enable = true;
      niri = {
        enable = true;
      };
      ssh.startAgent = false;
      fish.enable = true;
    };
    programs.dconf.enable = true;

    programs.git = {
      enable = true;
      config = {
        safe.directory = "/etc/nixos";
      };
    };

    services.nixseparatedebuginfod2.enable = true;

    environment = {
      sessionVariables = {
      };
      variables = {
        EDITOR = "hx";
        LIBCLANG_PATH = "${pkgs.libclang.lib}/lib";
        LESS = "-SRXFi";
        NIXPKGS_ALLOW_UNFREE = "1";
        VLC_PLUGIN_PATH = "${pkgs.vlc-bittorrent}";
      };
      pathsToLink = [
        "/libexec"
      ];
      systemPackages = with pkgs; [
        postgres-language-server
        wl-screenrec slurp
        android-tools
        inputs.agenix.packages.${stdenv.hostPlatform.system}.default
        update-systemd-resolved
        wl-clipboard
        xwayland-satellite
        grim
        ripgrep
        slurp
        wireplumber
        nerdctl
        man
        nautilus
        iftop
        jq
        htop
        git
        inotify-tools
        binutils
        gnutls
        gnumake
        # stremio
        alacritty
        kitty
        docker-compose
        gcc
        wget
        curl
        bind
        mkpasswd
        cachix
        tmux
        dmidecode
        fd
        ripgrep
        socat
        xdot
        graphviz
        libclang.lib
        pavucontrol
        pulseaudio-ctl
        vlc
        vlc-bittorrent
        nil
      ];
    };

    nixpkgs = {
      overlays = [
        (self: super: {
        })
        inputs.nix-snapshotter.overlays.default 
        inputs.nur.overlays.default
        inputs.niri.overlays.niri
      ];
      config = {
        allowBroken = true;
        allowUnfree = true;
        packageOverrides = pkgs: with pkgs; {
        };
        permittedInsecurePackages = [
          # "qtwebengine-5.15.19"
        ];
      };
    };

    nix = {
      package = pkgs.nixVersions.stable;
      registry = {
        n.flake = inputs.nixpkgs;
      };
      settings = {
        substituters = [
          "https://cache.nixos.org"
          "https://nix-community.cachix.org"
          "https://cache.nixos-cuda.org"
        ];
        trusted-public-keys = [
          "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
          "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
        ];
        max-jobs = lib.mkDefault 8;
        sandbox = false;
        trusted-users = [ "@wheel" ];
        allowed-users = [ "@wheel" ];
        auto-optimise-store = true;
        allow-import-from-derivation = true;
        accept-flake-config = true;
        system-features = [ "recursive-nix" "builder-rpc-v0"];
        extra-platforms = config.boot.binfmt.emulatedSystems;
        experimental-features = ["nix-command" "flakes" "impure-derivations" "ca-derivations" "dynamic-derivations" "recursive-nix"];
        keep-outputs = true;
        keep-derivations = false;
      };
      # extraOptions = ''
      # '';
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 30d"; # or +5
      };
      optimise = {
        automatic = true;
        dates = [ "weekly" ];
      };
    };

    system = {
      stateVersion = "22.11"; # keep to lowest possible to prove BC
      autoUpgrade = {
        enable = true;
        allowReboot = false;
        flake = "/etc/nixos";
        flags = [
          "--update-input" "nixpkgs"
          # "--commit-lock-file" 
          "--print-build-logs"
        ];
        dates = "weekly";
      };
    };
  };
}
