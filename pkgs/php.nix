{ lib, php }:

php.buildEnv {
  extensions =
    { enabled, all }:
    lib.unique (
      enabled
      ++ (with all; [
        curl
        gd
        iconv
        imagick
        intl
        mbstring
        mysqli
        mysqlnd
        zip
      ])
    );
  extraConfig = ''
    memory_limit = 512M
    max_execution_time = 120
    post_max_size = 64M
    upload_max_filesize = 64M
    date.timezone = UTC
  '';
}
