import Foundation

/// Generování konfigurací (čistě textové buildery + zápis do run/).
/// Vždy nejdřív validace (`nginx -t`, `php-fpm -t`) — tu řeší Engine před reloadem (§5).
public enum ConfigGenerator {

    public static func fastcgiParamsContent() -> String {
        """
        fastcgi_param QUERY_STRING $query_string;
        fastcgi_param REQUEST_METHOD $request_method;
        fastcgi_param CONTENT_TYPE $content_type;
        fastcgi_param CONTENT_LENGTH $content_length;
        fastcgi_param SCRIPT_NAME $fastcgi_script_name;
        fastcgi_param REQUEST_URI $request_uri;
        fastcgi_param DOCUMENT_URI $document_uri;
        fastcgi_param DOCUMENT_ROOT $document_root;
        fastcgi_param SERVER_PROTOCOL $server_protocol;
        fastcgi_param REQUEST_SCHEME $scheme;
        fastcgi_param HTTPS $https if_not_empty;
        fastcgi_param GATEWAY_INTERFACE CGI/1.1;
        fastcgi_param SERVER_SOFTWARE nginx;
        fastcgi_param REMOTE_ADDR $remote_addr;
        fastcgi_param REMOTE_PORT $remote_port;
        fastcgi_param SERVER_ADDR $server_addr;
        fastcgi_param SERVER_PORT $server_port;
        fastcgi_param SERVER_NAME $server_name;
        fastcgi_param REDIRECT_STATUS 200;
        """
    }

    /// Cesty v nginx configu vždy v uvozovkách — runtime leží pod „Application Support“ (mezera).
    private static func q(_ path: String) -> String { "\"\(path)\"" }

    public static func nginxMainConfig(paths: AppPaths, httpPort: Int) -> String {
        """
        pid \(q(paths.run + "/nginx.pid"));
        error_log \(q(paths.logs + "/nginx-main-error.log"));
        worker_processes 1;

        events {
            worker_connections 256;
        }

        http {
            access_log \(q(paths.logs + "/nginx-access.log"));
            client_max_body_size 256M;
            sendfile on;
            tcp_nopush on;
            gzip on;
            gzip_types text/plain text/css application/javascript application/json image/svg+xml;
            gzip_min_length 1024;
            client_body_temp_path \(q(paths.run + "/client_body"));
            proxy_temp_path \(q(paths.run + "/proxy"));
            fastcgi_temp_path \(q(paths.run + "/fastcgi"));
            uwsgi_temp_path \(q(paths.run + "/uwsgi"));
            scgi_temp_path \(q(paths.run + "/scgi"));
            include \(q(paths.run + "/sites/*.conf"));
        }
        """
    }

    /// Generace PrestaShopu z instalace (16 bez src/Core/Version.php a app/AppKernel.php, jinak 17+).
    public static func prestashopGeneration(path: String) -> Int {
        let fm = FileManager.default
        let versionFile = (path as NSString).appendingPathComponent("src/Core/Version.php")
        if let text = try? String(contentsOfFile: versionFile, encoding: .utf8),
           let range = text.range(of: "const VERSION = '([0-9.]+)'", options: .regularExpression) {
            let version = String(text[range]).components(separatedBy: "'")[1]
            let parts = version.split(separator: ".").compactMap { Int($0) }
            if parts.count >= 2, parts[0] == 1, parts[1] <= 6 { return 16 }
            return 17
        }
        if fm.fileExists(atPath: (path as NSString).appendingPathComponent("app/AppKernel.php")) {
            return 17
        }
        return 16
    }

    public static func siteConfig(project: Project, httpPort: Int, fpmSocket: String,
                                  paths: AppPaths, isDefault: Bool = false,
                                  httpsEnabled: Bool = false, httpsRedirect: Bool = true,
                                  httpsPort: Int = 8443, certPath: String = "", keyPath: String = "") -> String {
        let defaultFlag = isDefault ? " default_server" : ""
        let root = project.docrootPath
        let serverNames = isDefault ? "\(project.host) localhost" : project.host
        let frontController = project.framework == .laravel ? "/index.php?$query_string" : "/index.php?$args"

        // Zákazy přímého PHP v upload cestách musí stát PŘED obecným
        // `location ~ \.php$` — nginx u regex lokací vybírá první shodu.
        var denyLines: [String] = []
        switch project.framework {
        case .wordpress:
            denyLines += ["    location ~* ^/wp-content/uploads/.*\\.php$ {",
                          "        return 404;",
                          "    }"]
        case .prestashop:
            denyLines += ["    location ~* ^/(img|upload)/.*\\.php$ {",
                          "        return 404;",
                          "    }"]
            if prestashopGeneration(path: project.path) >= 17 {
                denyLines += ["    location ~* ^/var/cache/.*\\.php$ {",
                              "        return 404;",
                              "    }"]
            }
        default:
            break
        }

        var locationLines: [String] = [
            "    root \(q(root));",
            "    index index.php;",
            "    access_log \(q(paths.logs + "/\(project.id).access.log"));",
            "    error_log \(q(paths.logs + "/\(project.id).error.log"));",
            "    client_max_body_size 256M;",
            "",
            "    location ~ /\\.(git|svn|env) {",
            "        return 404;",
            "    }",
        ]
        if !denyLines.isEmpty {
            locationLines.append("")
            locationLines += denyLines
        }
        locationLines += [
            "",
            "    location ~ \\.php$ {",
            "        include \(q(paths.run + "/fastcgi_params"));",
            "        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;",
            "        fastcgi_pass \"unix:\(fpmSocket)\";",
            "        fastcgi_read_timeout 300;",
            "    }",
            "",
            "    location ~* \\.(css|js|mjs|png|jpe?g|gif|svg|ico|woff2?|ttf|eot)$ {",
            "        expires 1h;",
            "        add_header Cache-Control \"public\";",
            "        try_files $uri =404;",
            "    }",
            "",
            "    location / {",
            "        try_files $uri $uri/ \(frontController);",
            "    }",
        ]
        // Volitelný projektový include (§10.4) — úniková cesta mimo GUI.
        let extraInclude = (project.path as NSString).appendingPathComponent(".localnest/nginx.conf")
        if FileManager.default.fileExists(atPath: extraInclude) {
            locationLines += ["", "    include \(q(extraInclude));"]
        }
        let locations = locationLines.joined(separator: "\n")

        let httpBlock: String
        if httpsEnabled && httpsRedirect {
            httpBlock = [
                "server {",
                "    listen 127.0.0.1:\(httpPort)\(defaultFlag);",
                "    server_name \(serverNames);",
                "    return 301 https://\(project.host):\(httpsPort)$request_uri;",
                "}",
            ].joined(separator: "\n")
        } else {
            httpBlock = [
                "server {",
                "    listen 127.0.0.1:\(httpPort)\(defaultFlag);",
                "    server_name \(serverNames);",
                locations,
                "}",
            ].joined(separator: "\n")
        }
        guard httpsEnabled else { return httpBlock }

        let httpsBlock = [
            "server {",
            "    listen 127.0.0.1:\(httpsPort) ssl;",
            "    server_name \(serverNames);",
            "    ssl_certificate \(q(certPath));",
            "    ssl_certificate_key \(q(keyPath));",
            "    ssl_protocols TLSv1.2 TLSv1.3;",
            locations,
            "}",
        ].joined(separator: "\n")
        return httpBlock + "\n\n" + httpsBlock
    }

    public static func fpmConfig(paths: AppPaths, version: PhpVersion, mode: FpmMode) -> String {
        let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
        let pmBlock: String
        switch mode {
        case .ondemand:
            pmBlock = """
            pm = ondemand
            pm.max_children = 10
            pm.max_requests = 500
            """
        case .statik:
            pmBlock = """
            pm = static
            pm.max_children = 5
            pm.max_requests = 500
            """
        case .dynamic:
            pmBlock = """
            pm = dynamic
            pm.max_children = 10
            pm.start_servers = 2
            pm.min_spare_servers = 1
            pm.max_spare_servers = 3
            pm.max_requests = 500
            """
        }
        return """
        [global]
        pid = \(paths.run)/\(pool)-fpm.pid
        error_log = \(paths.logs)/\(pool)-fpm.log
        daemonize = yes

        [\(pool)]
        listen = \(paths.run)/\(pool).sock
        \(pmBlock)
        request_terminate_timeout = 300
        php_admin_value[error_log] = \(paths.logs)/\(pool)-error.log
        """
    }

    /// Cesta k socketu poolu dané verze (pool se sdílí napříč projekty, §5).
    public static func fpmSocket(paths: AppPaths, version: PhpVersion) -> String {
        let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
        return "\(paths.run)/\(pool).sock"
    }

    public static func phpIniContent(paths: AppPaths, version: PhpVersion,
                                     extensionDir: String, enabledShared: [String],
                                     memory: String = "512M", upload: String = "256M",
                                     timeSeconds: Int = 300) -> String {
        let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
        var lines = [
            "; vygenerováno aplikací LocalNest — needitovat ručně",
            "extension_dir = \"\(extensionDir)\"",
            "memory_limit = \(memory)",
            "max_execution_time = \(timeSeconds)",
            "max_input_time = \(timeSeconds)",
            "post_max_size = \(upload)",
            "upload_max_filesize = \(upload)",
            "display_errors = On",
            "display_startup_errors = On",
            "log_errors = On",
            "error_log = \(paths.logs)/\(pool)-error.log",
            "date.timezone = Europe/Prague",
        ]
        if enabledShared.contains("opcache") {
            lines.append("zend_extension = \"\(extensionDir)/opcache.so\"")
        }
        for ext in enabledShared where ext != "opcache" {
            lines.append("extension = \(ext).so")
        }
        // Vlastní build PHP 5.6: optimalizátor OPcache padá při zápisu do sdílené
        // paměti (SIGBUS v zend_block_optimization, ověřeno crash reportem) —
        // pro 5.6 se optimalizační průchody vypínají, cache zůstává zapnutá.
        if version == .v56 { lines.append("opcache.optimization_level=0") }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func mariadbConfig(paths: AppPaths, basedir: String, port: Int) -> String {
        """
        [client]
        socket = \(paths.run)/mariadb.sock
        default-character-set = utf8mb4

        [mysqld]
        basedir = \(basedir)
        datadir = \(paths.mariadbData)
        socket = \(paths.run)/mariadb.sock
        pid-file = \(paths.run)/mariadbd.pid
        port = \(port)
        bind-address = 127.0.0.1
        log-error = \(paths.logs)/mariadbd-error.log
        character-set-server = utf8mb4
        collation-server = utf8mb4_unicode_ci
        lower-case-table-names = 2
        sql_mode = NO_ENGINE_SUBSTITUTION
        max_allowed_packet = 256M
        """
    }

    // MARK: - zápis na disk

    public static func writeAll(paths: AppPaths, projects: [Project], httpPort: Int,
                                mariadbPort: Int, settings: Settings,
                                phpVersions: [PhpVersion],
                                phpExtensionDirs: [PhpVersion: String],
                                mariadbBasedir: String) throws {
        let fm = FileManager.default
        try paths.ensureDirectories()
        func write(_ content: String, _ rel: String) throws {
            let path = (paths.base as NSString).appendingPathComponent(rel)
            try content.write(toFile: path, atomically: true, encoding: .utf8)
        }
        try write(fastcgiParamsContent() + "\n", "run/fastcgi_params")
        try write(nginxMainConfig(paths: paths, httpPort: httpPort) + "\n", "run/nginx.conf")
        // per-projektální server bloky; výchozí (localhost) je fixture hello-php, jinak první projekt
        let sorted = projects.sorted { $0.id < $1.id }
        let defaultId = sorted.first { $0.id == "hello-php" }?.id ?? sorted.first?.id
        for project in sorted {
            let socket = fpmSocket(paths: paths, version: project.phpVersion)
            let conf = siteConfig(project: project, httpPort: httpPort, fpmSocket: socket,
                                  paths: paths, isDefault: project.id == defaultId,
                                  httpsEnabled: project.httpsEnabled,
                                  httpsRedirect: project.httpsRedirect,
                                  httpsPort: settings.httpsPort ?? 8443,
                                  certPath: paths.certs + "/\(project.id).crt",
                                  keyPath: paths.certs + "/\(project.id).key")
            try write(conf + "\n", "run/sites/\(project.id).conf")
        }
        for version in phpVersions {
            let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
            try write(fpmConfig(paths: paths, version: version, mode: settings.fpmMode) + "\n",
                      "run/\(pool)-fpm.conf")
            if let extDir = phpExtensionDirs[version] {
                // zapnutá sdílená rozšíření: explicitní volba z nastavení, jinak výchozí
                // opcache+intl — vždy jen ta, jejichž .so v adresáři skutečně existuje
                let candidates = settings.enabledExtensions[version.rawValue] ?? ["opcache", "intl"]
                let enabled = candidates.filter {
                    fm.fileExists(atPath: (extDir as NSString).appendingPathComponent("\($0).so"))
                }
                try write(phpIniContent(paths: paths, version: version, extensionDir: extDir,
                                        enabledShared: enabled,
                                        memory: settings.memoryPreset.rawValue,
                                        upload: settings.uploadPreset.rawValue,
                                        timeSeconds: settings.timePreset.seconds),
                          "run/\(pool).ini")
            }
        }
        try write(mariadbConfig(paths: paths, basedir: mariadbBasedir, port: mariadbPort) + "\n",
                  "run/mariadb.cnf")
    }
}
