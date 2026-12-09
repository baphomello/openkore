#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use lib "$RealBin/../deps";
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Encode qw(encode);
use MIME::Base64 qw(encode_base64);
use JSON::Tiny qw(decode_json);
use IPC::Open3;
use Symbol qw(gensym);

my $tool = File::Spec->catfile($RealBin, '..', '..', 'tools', 'roza-actor-dictionary.pl');
my $dir = tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, $_[0]) }
sub write_raw {
	my ($name, $data) = @_;
	open my $fh, '>:raw', path($name) or die $!;
	print {$fh} $data or die $!;
	close $fh or die $!;
}
sub read_raw {
	open my $fh, '<:raw', path($_[0]) or die $!;
	local $/;
	my $contents = <$fh>;
	close $fh or die $!;
	return $contents;
}
sub csv_field {
	my $value = shift;
	return $value unless $value =~ /[",\r\n]/;
	$value =~ s/"/""/g;
	return '"' . $value . '"';
}
sub row {
	my ($key, $en, $pt, $es, $count) = @_;
	my @values = ('') x $count;
	$values[0] = $key;
	for my $pair ([2, $en], [7, $pt], [15, $es]) {
		my ($index, $text) = @$pair;
		$values[$index] = encode_base64(encode('UTF-8', $text), '') if $index < $count && defined $text;
	}
	return join(',', map {csv_field($_)} @values) . "\r\n";
}
sub run_tool {
	my (@args) = @_;
	my $err = gensym;
	my $pid = open3(my $in, my $out, $err, $^X, $tool, @args);
	close $in;
	local $/;
	my $stdout = <$out> // '';
	my $stderr = <$err> // '';
	waitpid $pid, 0;
	return ($? >> 8, $stdout, $stderr);
}
sub run_for {
	my ($locale, $out, @inputs) = @_;
	return run_tool('--lang', $locale, '--output', path($out), map {path($_)} @inputs);
}

my $key = 'quoted,"key';
write_raw('one.csv', encode('UTF-8', row('one', 'Red Potion', 'Poção Vermelha', 'Poción roja', 16) . row('two', 'Tree', 'Árvore', undef, 14) . row($key, 'Star 🌟', 'Estrela 🌟', undef, 15)));
write_raw('two.csv', encode('UTF-8', row('one', 'Red Potion', 'Poção Vermelha', 'Poción roja', 16) . row('three', undef, 'Español', 'Español', 16)));
for my $case (
	['en', {'one' => 'Red Potion', 'two' => 'Tree', $key => 'Star 🌟'}],
	['pt', {'one' => 'Poção Vermelha', 'two' => 'Árvore', $key => 'Estrela 🌟', 'three' => 'Español'}],
	['es', {'one' => 'Poción roja', 'three' => 'Español'}],
) {
	my ($language, $expected) = @$case;
	my ($status, undef, $stderr) = run_for($language, "$language.json", 'one.csv', 'two.csv');
	is($status, 0, "$language conversion succeeds") or diag($stderr);
	is_deeply(decode_json(read_raw("$language.json")), $expected, "$language output matches UTF-8 and missing values");
}

my $multiline_key = "line\nbreak";
my $merged = row('merged', undef, 'Jogo', undef, 14) . row('merged', '007', undef, undef, 16) . row($multiline_key, 'Two lines', undef, undef, 16);
$merged =~ s/\r\n\z//;
write_raw('merged.csv', encode('UTF-8', $merged));
my ($status, undef, $merge_err) = run_for('en', 'merged.json', 'merged.csv');
is($status, 0, 'merging partial translations and final row without newline succeeds') or diag($merge_err);
is_deeply(decode_json(read_raw('merged.json')), {'merged' => '007', $multiline_key => 'Two lines'}, 'merges duplicate keys and preserves quoted multiline keys');

($status) = run_for('es', 'empty-locale.json', 'merged.csv');
is($status, 0, 'a locale with no translations can be exported');
is_deeply(decode_json(read_raw('empty-locale.json')), {}, 'missing translations produce an empty JSON object');

write_raw('bom.csv', "\xEF\xBB\xBF" . encode('UTF-8', row('bom-key', 'BOM', undef, undef, 14)));
($status) = run_for('en', 'bom.json', 'bom.csv');
is($status, 0, 'UTF-8 BOM at the start of a CSV is accepted');
is_deeply(decode_json(read_raw('bom.json')), {'bom-key' => 'BOM'}, 'BOM is not included in the dictionary key');

mkdir path('input-dir') or die $!;
mkdir path('nested-dir') or die $!;
mkdir path(File::Spec->catdir('input-dir', 'nested')) or die $!;
write_raw(File::Spec->catfile('input-dir', 'a.csv'), encode('UTF-8', row('one', 'Red Potion', 'Poção Vermelha', 'Poción roja', 16)));
write_raw(File::Spec->catfile('input-dir', 'b.CSV'), encode('UTF-8', row('directory', 'Directory', undef, undef, 16)));
write_raw(File::Spec->catfile('input-dir', 'ignored.txt'), 'not a CSV');
write_raw(File::Spec->catfile('input-dir', 'nested', 'ignored.csv'), 'not a CSV');
($status) = run_for('en', 'directory.json', 'input-dir', 'one.csv');
is($status, 0, 'directory can be combined with an explicit CSV including duplicate rows');
my $directory_json = decode_json(read_raw('directory.json'));
is($directory_json->{directory}, 'Directory', 'case-insensitive CSV extension is included');
is($directory_json->{one}, 'Red Potion', 'duplicate identical entries across directory and file are accepted');
ok(!exists($directory_json->{ignored}), 'non-CSV files and nested directories are not read');

($status) = run_for('en', 'empty-dir.json', 'one.csv', 'nested-dir');
isnt($status, 0, 'empty input directory is rejected even with another valid input');
ok(!-e path('empty-dir.json'), 'empty input directory leaves no output');

mkdir path('conflict-dir') or die $!;
write_raw(File::Spec->catfile('conflict-dir', 'a.csv'), encode('UTF-8', row('dir-key', 'First', undef, undef, 16)));
write_raw(File::Spec->catfile('conflict-dir', 'b.csv'), encode('UTF-8', row('dir-key', 'Second', undef, undef, 16)));
my ($dir_status, undef, $dir_error) = run_for('en', 'directory-conflict.json', 'conflict-dir');
isnt($dir_status, 0, 'conflicting duplicate keys in a directory are rejected');
like($dir_error, qr/b\.csv/, 'directory CSVs are read in sorted order');
ok(!-e path('directory-conflict.json'), 'directory conflict leaves no output');

write_raw('existing.json', 'keep original');
($status) = run_for('en', 'existing.json', 'one.csv');
isnt($status, 0, 'existing destination is refused');
is(read_raw('existing.json'), 'keep original', 'existing destination remains intact');

write_raw('conflict.csv', encode('UTF-8', row('one', 'Red Potion', 'Different', 'Poción roja', 16)));
($status) = run_for('en', 'conflict.json', 'one.csv', 'conflict.csv');
isnt($status, 0, 'conflicting duplicate in another language is rejected');
ok(!-e path('conflict.json'), 'conflicting input creates no output');

my @bad_base64 = ('') x 16;
$bad_base64[0] = 'bad'; $bad_base64[7] = 'invalid!';
write_raw('bad-base64.csv', join(',', @bad_base64) . "\n");
($status) = run_for('en', 'bad-base64.json', 'one.csv', 'bad-base64.csv');
isnt($status, 0, 'invalid base64 in any language is rejected');
ok(!-e path('bad-base64.json'), 'invalid base64 leaves no output');

$bad_base64[7] = 'Zh==';
write_raw('noncanonical.csv', join(',', @bad_base64) . "\n");
($status) = run_for('en', 'noncanonical.json', 'noncanonical.csv');
isnt($status, 0, 'noncanonical base64 is rejected');
ok(!-e path('noncanonical.json'), 'noncanonical base64 leaves no output');

my @bad_utf8 = ('') x 16;
$bad_utf8[0] = 'bad'; $bad_utf8[2] = encode_base64("\xff", '');
write_raw('bad-utf8.csv', join(',', @bad_utf8) . "\n");
($status) = run_for('en', 'bad-utf8.json', 'bad-utf8.csv');
isnt($status, 0, 'invalid UTF-8 translation is rejected');
ok(!-e path('bad-utf8.json'), 'invalid UTF-8 leaves no output');

write_raw('bad-key.csv', "\xff,,\n");
($status) = run_for('en', 'bad-key.json', 'bad-key.csv');
isnt($status, 0, 'invalid UTF-8 key is rejected');
ok(!-e path('bad-key.json'), 'invalid key leaves no output');

write_raw('bad-quote.csv', '"unterminated,,' . "\n");
($status) = run_for('en', 'bad-quote.json', 'bad-quote.csv');
isnt($status, 0, 'unterminated CSV quote is rejected');
ok(!-e path('bad-quote.json'), 'invalid CSV leaves no output');

write_raw('short.csv', "key,only-two\n");
($status) = run_for('en', 'short.json', 'short.csv');
isnt($status, 0, 'short CSV row is rejected');
ok(!-e path('short.json'), 'short row leaves no output');

write_raw('empty.csv', '');
($status) = run_for('en', 'empty.json', 'empty.csv');
isnt($status, 0, 'empty CSV is rejected');
ok(!-e path('empty.json'), 'empty CSV leaves no output');

($status) = run_for('en', 'missing.json', 'one.csv', 'missing.csv');
isnt($status, 0, 'missing later input is rejected');
ok(!-e path('missing.json'), 'missing later input leaves no output');

my $input_before = read_raw('one.csv');
($status) = run_for('en', 'one.csv', 'one.csv');
isnt($status, 0, 'input path is not overwritten as output');
is(read_raw('one.csv'), $input_before, 'input remains intact when output path matches it');

($status) = run_for('xx', 'bad-lang.json', 'one.csv');
isnt($status, 0, 'unknown locale is rejected');
ok(!-e path('bad-lang.json'), 'unknown locale leaves no output');

opendir(my $dh, $dir) or die $!;
my @temporary = grep { /^\.roza-actor-dictionary-/ } readdir $dh;
closedir $dh;
is_deeply(\@temporary, [], 'temporary files are removed');
done_testing();
