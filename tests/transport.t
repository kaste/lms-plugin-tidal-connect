use strict;
use warnings;
use Test::More;
use FindBin;
use lib $FindBin::Bin;
use PluginLib;
use File::Temp qw(tempdir);
use IO::Socket::SSL;
use POSIX ();
use JSON::PP;
use Plugins::TIDALConnect::Certificate;
use Plugins::TIDALConnect::Renderer;
use Protocol::WebSocket::Handshake::Client;

{ package MockClient; sub name { 'Kitchen' }
  package Slim::Utils::Prefs; sub preferences { bless {}, __PACKAGE__ } sub client { shift } sub get { 42 } }
my $dir = tempdir(CLEANUP=>1);
my ($key, $cert) = map { "$dir/$_" } qw(key.crt public.crt);
my $rc = system 'openssl', 'req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=localhost',
    '-addext','subjectAltName=IP:127.0.0.1','-keyout',$key,'-out',$cert;
plan skip_all => 'requires openssl to generate a temporary test certificate' if $rc;
my $bundle = join '', map { open my $f, '<', $_ or die $!; local $/; <$f> } ($cert, $key);
my $ctx = Plugins::TIDALConnect::Certificate::install($dir, $bundle);
ok $ctx, 'certificate and key loaded';
my $path = Plugins::TIDALConnect::Certificate::path($dir);
is((stat($path))[2] & 0777, 0600, 'private to LMS user') unless $^O eq 'MSWin32';
my $bad = $bundle; $bad =~ s/(BEGIN CERTIFICATE-----\s*)M/${1}!/;
ok !eval { Plugins::TIDALConnect::Certificate::install($dir, $bad); 1 }, 'bad replacement rejected';
ok Plugins::TIDALConnect::Certificate::context($path), 'previous identity still usable';
my $receiver = Plugins::TIDALConnect::Renderer->new(bless({},'MockClient'), '127.0.0.1', $ctx);
my $port = $receiver->port;
my $pid = fork(); defined $pid or die $!;
if (!$pid) {
    alarm 6;
    my $ok = eval {
        my $sock = IO::Socket::SSL->new(PeerHost=>'127.0.0.1',PeerPort=>$port,SSL_ca_file=>$cert,SSL_verify_mode=>1)
            or die 'TLS handshake: ' . IO::Socket::SSL::errstr();
        my $hs = Protocol::WebSocket::Handshake::Client->new(url=>"wss://127.0.0.1:$port/");
        print {$sock} $hs->to_string;
        while (!$hs->is_done) { my $n = sysread($sock, my $chunk, 8192); die 'upgrade EOF' unless $n; $hs->parse($chunk) or die 'upgrade refused' }
        my $msg = encode_json({command=>'startSession',appId=>'tidal',sessionCredential=>'test'});
        print {$sock} Protocol::WebSocket::Frame->new(type=>'text',masked=>1,buffer=>$msg)->to_bytes;
        my $frame = Protocol::WebSocket::Frame->new;
        my $answer;
        until (defined($answer = $frame->next_bytes)) { sysread($sock, my $b, 8192) or die 'session EOF'; $frame->append($b) }
        die 'no session' unless decode_json($answer)->{command} eq 'notifySessionStarted';
        1;
    };
    warn $@ unless $ok;
    POSIX::_exit($ok ? 0 : 1);
}
my $cv = AE::cv;
my $watch = AE::child $pid, sub { $cv->send($_[1]) };
is $cv->recv, 0, 'controller reaches the native Perl receiver over a verified TLS WebSocket';
$receiver->stop;
done_testing;
