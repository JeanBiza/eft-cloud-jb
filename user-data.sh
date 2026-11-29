#!/bin/bash
# =============================================================
#  EFT CCY0010 - Soluciones Cloud | Jean Bizama (JB)
#  User Data del Launch Template LT-JB (Amazon Linux 2023)
#  Capa web: Apache + PHP -> capa de datos: RDS MySQL Multi-AZ
#  Recursos estaticos: bucket S3 (static/)
# =============================================================
dnf update -y
dnf install -y httpd php php-mysqlnd mariadb105
systemctl enable --now httpd

# --- Metadatos de la instancia (IMDSv2) ----------------------
TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
MD="http://169.254.169.254/latest/meta-data"
INSTANCE_ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" $MD/instance-id)
AZ=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" $MD/placement/availability-zone)
PRIVATE_IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" $MD/local-ipv4)
cat > /var/www/html/meta.php <<EOF
<?php
\$INSTANCE_ID = '$INSTANCE_ID';
\$AZ = '$AZ';
\$PRIVATE_IP = '$PRIVATE_IP';
EOF

# --- Configuracion (EDITA ESTOS 3 VALORES) -------------------
cat > /var/www/html/config.php <<'EOF'
<?php
define('DB_HOST', 'rds-jb.cnutrac9pjds.us-east-1.rds.amazonaws.com');
define('DB_USER', 'admin');
define('DB_PASS', 'PEGA_AQUI_TU_CONTRASENA');
define('DB_NAME', 'eftdb');
define('S3_URL',  'https://s3-jb-eft-static-2026.s3.amazonaws.com/static');
EOF
chmod 640 /var/www/html/config.php
chown root:apache /var/www/html/config.php

# --- Health check para el Target Group -----------------------
echo "OK" > /var/www/html/health.html

# --- Aplicacion web ------------------------------------------
cat > /var/www/html/index.php <<'EOF'
<?php
require 'config.php';
require 'meta.php';

$dbOk = false; $dbError = ''; $rows = [];
mysqli_report(MYSQLI_REPORT_OFF);
$db = @new mysqli(DB_HOST, DB_USER, DB_PASS, DB_NAME, 3306);
if ($db->connect_errno) {
    $dbError = $db->connect_error;
} else {
    $dbOk = true;
    $db->query("CREATE TABLE IF NOT EXISTS mensajes (
        id INT AUTO_INCREMENT PRIMARY KEY,
        mensaje VARCHAR(200) NOT NULL,
        instancia VARCHAR(30) NOT NULL,
        az VARCHAR(20) NOT NULL,
        fecha TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )");
    if ($_SERVER['REQUEST_METHOD'] === 'POST' && trim($_POST['mensaje'] ?? '') !== '') {
        $stmt = $db->prepare("INSERT INTO mensajes (mensaje, instancia, az) VALUES (?, ?, ?)");
        $msg = mb_substr(trim($_POST['mensaje']), 0, 200);
        $stmt->bind_param('sss', $msg, $INSTANCE_ID, $AZ);
        $stmt->execute();
        header('Location: /');   // patron PRG: evita reenviar el formulario
        exit;
    }
    $res = $db->query("SELECT mensaje, instancia, az, fecha FROM mensajes ORDER BY id DESC LIMIT 10");
    while ($r = $res->fetch_assoc()) { $rows[] = $r; }
    $dbVersion = $db->server_info;
}
function e($s) { return htmlspecialchars($s, ENT_QUOTES, 'UTF-8'); }
?>
<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>EFT Cloud JB - Arquitectura 3 capas</title>
  <link rel="stylesheet" href="<?= e(S3_URL) ?>/styles.css">
</head>
<body>
<header>
  <img src="<?= e(S3_URL) ?>/logo.svg" alt="Logo EFT Cloud JB" height="48">
  <h1>Arquitectura de 3 capas en AWS &mdash; Jean Bizama</h1>
</header>
<main>
  <div class="card">
    <h2>Capa web (EC2 en Auto Scaling Group)</h2>
    <p>Esta respuesta la sirvió la instancia <b><?= e($INSTANCE_ID) ?></b>
       (IP privada <?= e($PRIVATE_IP) ?>) en la zona
       <span class="badge az"><?= e($AZ) ?></span></p>
    <p>Recarga la página (F5) para ver cómo el Application Load Balancer reparte el tráfico entre zonas.</p>
  </div>

  <div class="card">
    <h2>Capa de datos (RDS MySQL Multi-AZ)</h2>
    <?php if ($dbOk): ?>
      <p><span class="badge ok">Conectado</span> MySQL <?= e($dbVersion) ?> &middot; BD <b><?= e(DB_NAME) ?></b></p>
      <form method="post">
        <input type="text" name="mensaje" maxlength="200" placeholder="Escribe un mensaje para guardarlo en RDS" required>
        <button type="submit">Guardar</button>
      </form>
      <table>
        <tr><th>Mensaje</th><th>Instancia</th><th>AZ</th><th>Fecha</th></tr>
        <?php foreach ($rows as $r): ?>
          <tr><td><?= e($r['mensaje']) ?></td><td><?= e($r['instancia']) ?></td><td><?= e($r['az']) ?></td><td><?= e($r['fecha']) ?></td></tr>
        <?php endforeach; ?>
        <?php if (!$rows): ?><tr><td colspan="4">Aún no hay mensajes.</td></tr><?php endif; ?>
      </table>
    <?php else: ?>
      <p><span class="badge err">Sin conexión</span> <?= e($dbError) ?></p>
    <?php endif; ?>
  </div>

  <div class="card">
    <h2>Almacenamiento (Amazon S3)</h2>
    <p>El logo y la hoja de estilos de esta página se cargan desde el bucket
       <b>s3-jb-eft-static-2026</b> (carpeta <code>static/</code>).</p>
  </div>
</main>
<footer>EFT CCY0010 Soluciones Cloud &middot; Duoc UC &middot; JB</footer>
</body>
</html>
EOF

rm -f /var/www/html/index.html
systemctl restart httpd
