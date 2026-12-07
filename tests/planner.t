use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempfile);
use FindBin;
use JSON::PP qw(decode_json encode_json);
use Test::More;

my $tool = File::Spec->catfile($FindBin::Bin, '..', 'curriculum-equivalence.pl');
my $example = File::Spec->catfile($FindBin::Bin, '..', 'demo', 'transfer.json');
sub run_cli {
    my ($file, $target) = @_;
    open my $pipe, '-|', $^X, $tool, '--input', $file, '--target', $target or die "$!";
    my $output = do { local $/; <$pipe> };
    close $pipe;
    return ($? >> 8, $output);
}
sub fixture {
    my ($update) = @_;
    open my $in, '<:raw', $example or die "$!";
    my $data = do { local $/; decode_json(<$in>) };
    close $in;
    $update->($data);
    my ($out, $file) = tempfile(UNLINK => 1);
    binmode $out;
    print {$out} encode_json($data);
    close $out;
    return $file;
}
my ($status, $raw) = run_cli($example, 'BSIT-2026');
is($status, 1, 'unmet requirements produce exit 1 and JSON');
my $report = decode_json($raw);
is($report->{met_count}, 3, 'three of five requirements satisfied');
is_deeply($report->{unmet_requirements}, [qw(DataElective NetworkLab)], 'both unmet requirements listed');
my %rows = map { $_->{requirement} => $_ } @{$report->{requirements}};
is($rows{AppliedSQL}{assigned_attempt}{id}, 'a_old_db', 'exclusive course assigned once');
is($rows{DatabaseCore}{assigned_attempt}{id}, 'a_modern_db', 'equivalence avoids extra conflict');
is($rows{DataElective}{status}, 'shared_course_conflict', 'distinguishes competing eligible course');
is_deeply($rows{DataElective}{eligible_attempts}, [{attempt => 'a_old_db', assigned_to => 'AppliedSQL'}],
    'shows which requirement holds the disputed course');
is_deeply($rows{NetworkLab}{rejected_attempts},
    [{attempt => 'a_failed_lab', reason => 'not_passed'},
     {attempt => 'a_old_network', reason => 'incompatible_version'},
     {attempt => 'a_short_network', reason => 'insufficient_credits'}], 'audits why near-matches were rejected');
my ($legacy_status, $legacy) = run_cli($example, 'BSIT-2024');
is($legacy_status, 0, 'same transcript fully satisfies the older fixture plan');
is(decode_json($legacy)->{met_count}, 1, 'audit is scoped to requested plan');
my $reordered = fixture(sub {
    my $data = shift;
    @{$data->{attempts}} = reverse @{$data->{attempts}};
    @{$data->{plans}} = reverse @{$data->{plans}};
    @{$data->{plans}[0]{requirements}} = reverse @{$data->{plans}[0]{requirements}};
});
my (undef, $new_raw) = run_cli($reordered, 'BSIT-2026');
is($raw, $new_raw, 'deterministic across fixture array ordering');

my $augment = fixture(sub {
    my $data = shift;
    $data->{plans} = [{version => 'TestPlan', requirements => []}];
    $data->{attempts} = [map {
        {id => "attempt_$_", course => "course_$_", version => 'one', credits => 3, result => 'passed'}
    } qw(a b c)];
    for my $spec (['req_a', 'a', 'b'], ['req_b', 'a', 'c'], ['req_c', 'a', 'c']) {
        my ($id, @accepted) = @$spec;
        push @{$data->{plans}[0]{requirements}}, {id => $id, minimum_credits => 3,
            accepts => [map { {course => "course_$_", version => 'one'} } @accepted]};
    }
});
my ($aug_status, $aug_report) = run_cli($augment, 'TestPlan');
is($aug_status, 0, 'augmenting paths solve a graph where sorted greedy allocation fails');
is(decode_json($aug_report)->{met_count}, 3, 'all three courses used once');

my $repeat = fixture(sub {
    my $data = shift;
    push @{$data->{attempts}}, { %{$data->{attempts}[0]}, id => 'repeat', version => 'catalog-2025' };
});
my $string_credits = fixture(sub { $_[0]{attempts}[0]{credits} = '5' });
my $duplicate_acceptance = fixture(sub {
    my $accepts = $_[0]{plans}[0]{requirements}[0]{accepts};
    push @$accepts, $accepts->[0];
});
for my $case ([$repeat, 'BSIT-2026', 'repeat even across versions'],
             [$string_credits, 'BSIT-2026', 'string credit count'],
             [$duplicate_acceptance, 'BSIT-2026', 'duplicate rule'],
             [$example, 'Unknown', 'unknown target']) {
    my ($exit, $json) = run_cli($case->[0], $case->[1]);
    is($exit, 2, "rejects $case->[2]");
    ok(!$json, 'invalid input generates no report');
}
done_testing;
