$config = sz_load_config()
$extensions = sz_extensions('/vagrant/extensions')
$loadable_extensions = sz_extensions('/vagrant/extensions', 2)
$global_extensions = chassis_get_global_extensions()
$php_extensions = [ 'curl', 'gd', 'mysql' ]

if $global_extensions {
	class { $global_extensions:
		config => $config,
	}
}

if $loadable_extensions {
	class { $loadable_extensions:
		config => $config,
	}
}
include apt

class { 'chassis::php':
	extensions   => $php_extensions,
	version      => $config[php],
	upload_size  => $config[upload_size],
	memory_limit => $config[memory_limit],
	require => [
		Class['apt'],
	]
}

package { 'git-core':
	ensure => installed
}

$mysql_defaults = {
	client => {
		'default-character-set' => $config[database][charset]
	},
	mysql => {
		'default-character-set' => $config[database][charset]
	},
	mysqld => {
		'collation-server'              => $config[database][collation],
		'character-set-server'          => $config[database][charset],
		# Chassis uses mysql_native_password for its database users. MySQL 8.0 and 8.4
		# need different settings for that, and ignore unknown ones that start with loose_.
		'loose_default_authentication_plugin' => 'mysql_native_password',
		'loose_mysql_native_password'         => 'ON',
		# Leaves out the MySQL module's `ssl` setting, which MySQL 8.4 doesn't support.
		'ssl-disable'                         => true,
	},
}

# Allow MySQL options to be added or overridden.
$mysql_overrides = stdlib::merge( $mysql_defaults, $config['mysql'] )

# Allow MySQL package name to be overridden so we can easily support MariaDB.
if $config['mysql'] and $config['mysql']['package_name'] != undef {
	$mysql_package_name_overrides = $config['mysql']['package_name']
} else {
	$mysql_package_name_overrides = 'mysql-server'
}

class { 'mysql::server':
  service_name     => 'mysql',
	root_password    => 'password',
	restart          => true,
	override_options => $mysql_overrides,
	package_name     => $mysql_package_name_overrides
}

class { 'mysql::client':
	package_name => 'mysql-client'
}

class { 'mysql::bindings':
	client_dev_package_name => 'libmysqlclient-dev',
	daemon_dev_package_name => 'libmysqld-dev'
}

class { 'chassis':
	require => Class['chassis::php'],
}

$subdomains = ( $config[multisite] == 'subdomains' )

class { 'chassis::hosts':
	aliases    => $config[hosts],
	subdomains => $subdomains,
}

chassis::wp { $config['hosts'][0]:
	location            => $config[mapped_paths][base],
	wpdir               => $config[mapped_paths][wp],
	contentdir          => $config[mapped_paths][content],
	upload_size         => $config[upload_size],
	memory_limit        => $config[memory_limit],
	hosts               => $config[hosts],
	database            => $config[database][name],
	database_user       => $config[database][user],
	database_password   => $config[database][password],
	database_prefix     => $config[database][prefix],
	database_charset    => $config[database][charset],
	database_collation  => $config[database][collation],
	network             => $config[multisite],
	admin_user          => $config[admin][user],
	admin_email         => $config[admin][email],
	admin_password      => $config[admin][password],
	machine_name        => $config[machine_name],
	sitename            => $config[website][name],

	extensions          => $extensions,
	global_extensions   => $global_extensions,

	require => [
		Class['chassis::php'],
		Package['git-core'],
		Class['mysql::server'],
	]
}

chassis::content { $config['hosts'][0]:
	location => $config[mapped_paths][base],
	plugins  => $config[plugins],
	themes   => $config[themes],

	# These tasks will not run unless WP is installed.
	require  => Chassis::Wp[ $config['hosts'][0] ],
}

# Add a custom Nginx index.html with troubleshooting.
file  { '/var/www/html/index.html':
	content => template('chassis/index.html.erb'),
	require => Service['nginx']
}
