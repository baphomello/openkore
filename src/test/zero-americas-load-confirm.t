#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Misc;
use Network::MessageTokenizer;
use Network::Receive;

my $path = "$RealBin/../../tables/kRO/ZeroAmericas/recvpackets.txt";
open my $table, '<', $path or die "Cannot open receive table: $!";
my %packets;
while (<$table>) {
	my ($id, $length) = /^([0-9A-Fa-f]{4})\s+(-?\d+)/ or next;
	$packets{uc $id} = {length => 0 + $length};
}
close $table;

is($packets{'0B1B'}{length}, 2, 'load confirmation has two-byte framing');
my $receiver = Network::Receive->create(undef, 'ZeroAmericas');
is($receiver->{packet_list}{'0B1B'}[0], 'load_confirm', 'load confirmation uses inherited handler');

my $confirm = pack('v', 0x0B1B);
my $next = pack('v v', 0x0B18, 0);
my $tokenizer = Network::MessageTokenizer->new(\%packets);
my $type;
$tokenizer->add($confirm . $next);
is($tokenizer->readNext(\$type), $confirm, 'reads confirmation before next frame');
is($type, Network::MessageTokenizer::KNOWN_MESSAGE(), 'confirmation is known');
is($tokenizer->readNext(\$type), $next, 'reads following frame separately');
is($tokenizer->getBuffer, '', 'coalesced stream is consumed');

$tokenizer->add(substr($confirm, 0, 1));
ok(!defined $tokenizer->readNext(\$type), 'holds fragmented opcode');
$tokenizer->add(substr($confirm, 1) . substr($next, 0, 1));
is($tokenizer->readNext(\$type), $confirm, 'reassembles fragmented confirmation');
ok(!defined $tokenizer->readNext(\$type), 'holds next partial opcode');
$tokenizer->add(substr($next, 1));
is($tokenizer->readNext(\$type), $next, 'reassembles following frame');
is($tokenizer->getBuffer, '', 'fragmented stream is consumed');
done_testing();
