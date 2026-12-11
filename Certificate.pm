package Plugins::TIDALConnect::Certificate;

use strict;
use AnyEvent::TLS;
use File::Spec;
use File::Temp;
use Net::SSLeay;

# Keep the PEM outside the plugin, HTML tree, and preference values. Replace it
# only after the TLS library has accepted both the chain and the matching key.
sub install {
	my ($dir, $pem) = @_;
	die 'invalid PEM' unless defined $pem && !ref($pem) && length($pem) <= 64 * 1024;
	$pem =~ s/\r//g;
	die 'expected unencrypted certificate and key' unless $pem =~ /-----BEGIN CERTIFICATE-----/
		&& $pem =~ /-----BEGIN (?:EC |RSA )?PRIVATE KEY-----/ && $pem !~ /ENCRYPTED/;
	my $tmp = File::Temp->new(DIR => $dir, TEMPLATE => '.tidalconnect-XXXXXXXX', UNLINK => 1);
	binmode $tmp;
	print {$tmp} $pem or die 'cannot write certificate';
	close $tmp or die 'cannot save certificate';
	my $ctx = context($tmp->filename);
	rename($tmp->filename, path($dir)) or die 'cannot replace certificate';
	return $ctx;
}

sub context {
	my ($path) = @_;
	my $ctx = AnyEvent::TLS->new(cert_file => $path, dh => undef, sslv3 => 0, tlsv1 => 0);
	Net::SSLeay::CTX_check_private_key($ctx->ctx) or die 'key does not match certificate';
	Net::SSLeay::CTX_set_options($ctx->ctx, Net::SSLeay::OP_NO_TLSv1_1());
	return $ctx;
}

sub path { File::Spec->catfile($_[0], 'tidalconnect-device.pem') }

1;
