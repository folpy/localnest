<?php
// Fixture projekt pro smoke testy (Fáze 1): vrací verzi PHP a stav povinných extensionů.
header("Content-Type: text/plain; charset=utf-8");
$checks = ["intl", "mysqli", "pdo_mysql", "mbstring", "gd", "zip", "soap", "xsl"];
$parts = [];
foreach ($checks as $ext) {
    $parts[] = $ext . "=" . (extension_loaded($ext) ? "1" : "0");
}
echo "LocalNest fixture PHP " . phpversion() . " " . implode(" ", $parts) . " opcache=" . (function_exists("opcache_get_status") ? "1" : "0") . "\n";
