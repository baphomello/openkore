#!/usr/bin/env perl
use strict;
use warnings;
use Getopt::Long qw(GetOptions);
use MIME::Base64 qw(decode_base64 encode_base64);
use Encode qw(decode FB_CROAK LEAVE_SRC);
use JSON::PP ();
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);

my ($language, $output);
GetOptions('lang=s' => \$language, 'output=s' => \$output)
	or die "Usage: perl tools/roza-actor-dictionary.pl --lang en|pt|es --output FILE INPUT [...]\n";
die "Usage: perl tools/roza-actor-dictionary.pl --lang en|pt|es --output FILE INPUT [...]\n"
	unless defined($language) && $language =~ /\A(?:en|pt|es)\z/ && defined($output) && length($output) && @ARGV;

my @inputs;
for my $path (@ARGV) {
	if (-d $path) {
		opendir(my $dir, $path) or die "Cannot read input directory $path: $!\n";
		my @entries = sort grep { /\.csv\z/i && -f File::Spec->catfile($path, $_) } readdir $dir;
		closedir($dir) or die "Cannot close input directory $path: $!\n";
		die "No CSV files found in input directory $path\n" unless @entries;
		push @inputs, map { File::Spec->catfile($path, $_) } @entries;
	} else {
		push @inputs, $path;
	}
}

my %columns = (en => 2, pt => 7, es => 15);
my %names = map { $_ => {} } keys %columns;
my $records = 0;
for my $path (@inputs) {
	open my $input, '<:raw', $path or die "Cannot read input $path: $!\n";
	read_csv($input, sub {
		my ($fields, $row) = @_;
		return if @$fields == 1 && $fields->[0] eq '';
		die "Invalid row $row in $path: expected at least three fields\n" if @$fields < 3;
		my $key = eval { decode('UTF-8', $fields->[0], FB_CROAK | LEAVE_SRC) };
		die "Invalid row $row in $path: empty or invalid UTF-8 key\n" if $@ || !defined($key) || !length($key);
		for my $locale (qw(en pt es)) {
			my $encoded = $fields->[$columns{$locale}];
			next unless defined($encoded) && length($encoded);
			die "Invalid base64 at row $row in $path ($locale)\n"
				unless $encoded =~ /\A(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?\z/;
			my $bytes = decode_base64($encoded);
			die "Invalid base64 at row $row in $path ($locale)\n" unless encode_base64($bytes, '') eq $encoded;
			my $value = eval { decode('UTF-8', $bytes, FB_CROAK | LEAVE_SRC) };
			die "Invalid UTF-8 at row $row in $path ($locale)\n" if $@ || !defined($value);
			die "Conflicting translation at row $row in $path ($locale)\n"
				if exists($names{$locale}{$key}) && $names{$locale}{$key} ne $value;
			$names{$locale}{$key} = $value;
		}
		$records++;
	});
	close $input or die "Cannot close input $path: $!\n";
}
die "No localization rows found\n" unless $records;

my $encoded = JSON::PP->new->canonical->ascii->encode($names{$language});
my ($temp, $temp_path) = tempfile('.roza-actor-dictionary-XXXXXXXX', DIR => dirname($output), UNLINK => 1);
binmode($temp, ':raw') or die "Cannot set temporary output mode: $!\n";
print {$temp} $encoded or die "Cannot write temporary output: $!\n";
close $temp or die "Cannot close temporary output: $!\n";
link($temp_path, $output) or die "Cannot create output $output without overwriting: $!\n";
print scalar(keys %{$names{$language}}), " translations written\n";

sub read_csv {
	my ($input, $accept) = @_;
	my @fields;
	my ($field, $state, $skip_lf, $row) = ('', 'start', 0, 1);
	my $first = 1;
	while (1) {
		$! = 0;
		my $line = <$input>;
		if (!defined $line) {
			die "Cannot read CSV data: $!\n" if $!;
			last;
		}
		$line =~ s/\A\xEF\xBB\xBF// if $first;
		$first = 0;
		for my $char (split //, $line) {
			if ($skip_lf) {
				$skip_lf = 0;
				next if $char eq "\n";
			}
			if ($state eq 'quoted') {
				if ($char eq '"') { $state = 'after_quote' } else { $field .= $char }
				next;
			}
			if ($state eq 'after_quote' && $char eq '"') {
				$field .= '"';
				$state = 'quoted';
				next;
			}
			if ($char eq ',') {
				push @fields, $field;
				$field = '';
				$state = 'start';
				next;
			}
			if ($char eq "\r" || $char eq "\n") {
				push @fields, $field;
				$accept->(\@fields, $row++);
				@fields = ();
				$field = '';
				$state = 'start';
				$skip_lf = $char eq "\r";
				next;
			}
			die "Invalid CSV quoting at row $row\n" if $state eq 'after_quote';
			if ($char eq '"') {
				die "Invalid CSV quoting at row $row\n" unless $state eq 'start';
				$state = 'quoted';
			} else {
				$field .= $char;
				$state = 'unquoted';
			}
		}
	}
	die "Unterminated CSV quote at row $row\n" if $state eq 'quoted';
	if (@fields || length($field) || $state ne 'start') {
		push @fields, $field;
		$accept->(\@fields, $row);
	}
}
