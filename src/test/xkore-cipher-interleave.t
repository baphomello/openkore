#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Network::XKore;
use Network::Send;
use Network::MessageTokenizer;
use Network;
use Globals;

{
	package Local::CipherTransport;
	use base 'Network::XKore';
	sub serverAlive { 1 }
	sub getState { $_[0]{state} }
	sub serverSend { push @{$_[0]{sent}}, $_[1] }
}
{
	package Local::CipherSender;
	use base 'Network::Send';
	sub process {
		my ($self, $tokenizer) = @_;
		my @messages;
		my $type;
		while (my $msg = $tokenizer->readNext(\$type)) { push @messages, $msg }
		return @messages;
	}
}

my ($seed, $add, $mul) = (0x11223344, 3, 5);
my ($map_login, $native_one, $synthetic, $native_two) = (0x0436, 0x0101, 0x0102, 0x0103);
my %lengths = map { sprintf('%04X', $_) => {length => 2} } ($map_login, $native_one, $synthetic, $native_two);
my $net = bless {state => Network::IN_GAME(), sent => [], tokenizer => Network::MessageTokenizer->new(\%lengths)}, 'Local::CipherTransport';
my $sender = bless {net => $net, packet_lut => {map_login => '0436'}, encryption => {crypt_key_1 => $seed, crypt_key_2 => $add, crypt_key_3 => $mul, crypt_key => 0}}, 'Local::CipherSender';
$Globals::messageSender = $sender;
$Globals::masterServer = {serverType => 'Zero'};

sub next_key { return ($_[0] * $mul + $add) & 0xFFFFFFFF }
sub encode_message {
	my ($keyref, $id) = @_;
	$$keyref = next_key($$keyref);
	return pack('v', $id ^ (($$keyref >> 16) & 0x7FFF));
}
sub decode_message {
	my ($keyref, $msg) = @_;
	$$keyref = next_key($$keyref);
	return unpack('v', $msg) ^ (($$keyref >> 16) & 0x7FFF);
}
sub delivered {
	my ($keyref, $expected, $name) = @_;
	my $msg = shift @{$net->{sent}};
	ok(defined $msg, "$name emitted");
	is(decode_message($keyref, $msg), $expected, "$name accepted by synthetic server");
}

$net->resetPacketState;
is($sender->{encryption}{crypt_key}, 0, 'reset starts outbound state inactive');
my ($client_key, $server_key) = ($seed, $seed);
$net->onClientData(encode_message(\$client_key, $map_login));
delivered(\$server_key, $map_login, 'native map login');
$net->onClientData(encode_message(\$client_key, $native_one));
delivered(\$server_key, $native_one, 'first native packet');
$sender->sendToServer(pack('v', $synthetic));
delivered(\$server_key, $synthetic, 'synthetic packet');
$net->onClientData(encode_message(\$client_key, $native_two));
delivered(\$server_key, $native_two, 'native packet after synthetic packet');
is(scalar @{$net->{sent}}, 0, 'no extra packets emitted');
isnt($client_key, $server_key, 'native and server sequences differ after insertion');

$net->resetPacketState;
is($sender->{encryption}{crypt_key}, 0, 'reconnection clears outbound key');
($client_key, $server_key) = ($seed, $seed);
$net->onClientData(encode_message(\$client_key, $map_login));
delivered(\$server_key, $map_login, 'native map login after reconnection');
$net->onClientData(encode_message(\$client_key, $native_one));
delivered(\$server_key, $native_one, 'native packet after reconnection');

$net->resetPacketState;
my $native_key = $seed;
my $ciphertext = encode_message(\$native_key, $map_login);
$sender->{encryption}{crypt_key} = $seed;
my $candidate = $ciphertext;
$net->decryptMessageID(\$candidate);
is($candidate, $ciphertext, 'preinitializing outbound key alone leaves native key inactive');
isnt(unpack('v', $candidate), $map_login, 'preinitialized outbound key alone does not decode native login');

($client_key, $server_key) = ($seed, $seed);
is(decode_message(\$server_key, encode_message(\$client_key, $map_login)), $map_login, 'transparent model initially accepts native login');
is(decode_message(\$server_key, encode_message(\$client_key, $native_one)), $native_one, 'transparent model initially accepts native packet');
my $injected_key = $server_key;
is(decode_message(\$server_key, encode_message(\$injected_key, $synthetic)), $synthetic, 'transparent model accepts inserted packet');
isnt(decode_message(\$server_key, encode_message(\$client_key, $native_two)), $native_two, 'unchanged native packet diverges after inserted packet in cipher model');

$net->resetPacketState;
$sender->{encryption} = {};
$Globals::enc_val1 = 0;
$Globals::enc_val2 = 0;
$net->{sent} = [];
$net->onClientData(pack('v', $map_login));
$sender->sendToServer(pack('v', $synthetic));
$net->onClientData(pack('v', $native_two));
is_deeply($net->{sent}, [map {pack('v', $_)} ($map_login, $synthetic, $native_two)], 'unconfigured cipher forwards interleaved plaintext unchanged');

$Globals::config{XKore_clientStream} = 1;
$net->resetPacketState;
$net->{sent} = [];
my $plain = pack('v', $map_login);
$net->onClientData(substr($plain, 0, 1));
is(scalar @{$net->{sent}}, 0, 'plaintext fragmented header waits for completion');
$net->onClientData(substr($plain, 1));
is_deeply($net->{sent}, [$plain], 'plaintext fragmented header forwards one packet');

$net->resetPacketState;
$net->{sent} = [];
$sender->{encryption} = {crypt_key_1 => $seed, crypt_key_2 => $add, crypt_key_3 => $mul, crypt_key => 0};
my $fragment_key = $seed;
my $encrypted = encode_message(\$fragment_key, $map_login);
{
	local $TODO = 'encrypted client stream is not buffered across frames';
	$net->onClientData(substr($encrypted, 0, 1));
	is(scalar @{$net->{sent}}, 0, 'encrypted fragmented header waits for completion');
	$net->onClientData(substr($encrypted, 1));
	is(scalar @{$net->{sent}}, 1, 'encrypted fragmented header forwards one packet');
}

done_testing();
