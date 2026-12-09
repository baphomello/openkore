package zeroAmericasXKore;

use strict;
use Plugins;
use Globals;

Plugins::register('zeroAmericasXKore', 'Zero Americas XKore map-login bridge', \&unload);

my $hook = Plugins::addHook('Network::serverSend/pre', \&serverSendPre);

sub unload {
	Plugins::delHook($hook) if $hook;
}

sub serverSendPre {
	my (undef, $args) = @_;
	return unless $config{XKore} && $config{XKore} eq '1';
	return unless $masterServer && (($masterServer->{serverType} || '') eq 'ROza' || ($masterServer->{serverType} || '') eq 'ZeroAmericas');
	return unless $messageSender && $messageSender->{encryption};
	return unless $messageSender->{encryption}->{crypt_key_3};

	my $message = $args->{msg};
	return unless ref($message) eq 'SCALAR' && length($$message) >= 2;

	my $mapLogin = $messageSender->{packet_lut}{map_login};
	return unless defined $mapLogin;

	my $switch = sprintf('%04X', unpack('v', substr($$message, 0, 2)));
	my $wireMapLogin = $switch eq '0436';
	return unless $switch eq uc($mapLogin) || $wireMapLogin;

	$messageSender->{encryption}->{crypt_key} = $messageSender->{encryption}->{crypt_key_1};
}

1;
