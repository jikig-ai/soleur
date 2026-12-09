# sh-tok.pl <mode> — the ONE gh-pr-merge/ready shell-word tokenizer of .claude/hooks/pre-merge-rebase.sh (`_sh_tok`;
# ADR-342, CTO ruling R6 Q1). Reads the command (gate) or argument residues (args, strip, repos) on stdin; the modes
# and record fields are documented at `_sh_tok` in the hook. A compile or runtime failure exits non-zero, which the
# hook reports as its own cause ("the gate's tokenizer failed"). Check: perl -c .claude/hooks/lib/sh-tok.pl
use strict; use warnings;
my $mode = shift(@ARGV) // "gate";
my $s = do { local $/; <STDIN> } // "";
# `pr` then the verb, with gh's pr-level -R/--repo flag allowed between them (`gh pr -R o/r merge 5`).
my $CAND = qr/(?:^|[^[:alnum:]_-])pr(?:\s+(?:-R|--repo)(?:=|\s+)\S+|\s+-R\S+)*\s+(?:merge|ready)(?:[^[:alnum:]_-]|$)|pulls\/[^\/\s]+\/merge(?:[^[:alnum:]_-]|$)|mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|markPullRequestReadyForReview/i;
my $GQL = qr/mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|markPullRequestReadyForReview/i;
my ($BAD, $SEEN, @REC) = (0, 0);
my %WRAP = map { $_ => 1 } qw(sudo env command exec nice nohup time timeout gtimeout rtk builtin stdbuf ionice then do else elif if while until ! { } --);
# A wrapper's options that take the next word as their value (`timeout -s KILL 600 bash`, `env -u X bash`).
my %WVAL = (timeout => {map { $_ => 1 } qw(-s -k --signal --kill-after)},
            env => {map { $_ => 1 } qw(-u -C -S --unset --chdir --split-string)},
            sudo => {map { $_ => 1 } qw(-u -g -C -D -h -p -r -t -U -T --user --group --close-from --chdir --host --prompt --role --type --other-user --command-timeout)},
            nice => {map { $_ => 1 } qw(-n --adjustment)}, stdbuf => {map { $_ => 1 } qw(-i -o -e)},
            ionice => {map { $_ => 1 } qw(-c -n -p -P -u)});
$WVAL{gtimeout} = $WVAL{timeout};
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ksh);
my %INTERP = map { $_ => 1 } qw(python python3 node perl ruby);
# A pipe stage reading its stdin as code (fix round 3): each interpreter's inline-code switch, the words that
# show inline code reads stdin, and the xargs/parallel options that take the next word as their value.
my %ICODE = (python => qr/^-[A-Za-z]*c/, python3 => qr/^-[A-Za-z]*c/, node => qr/^-[A-Za-z]*[ep]$|^--(eval|print)$/,
             perl => qr/^-[A-Za-z]*[eE]/, ruby => qr/^-[A-Za-z]*e/);
my %IVAL = map { $_ => 1 } qw(-W -X -r -I --require);
my $STDIN = qr/stdin|ARGF|\bgets\b|readFileSync\(\s*0|<>/i;
my $RUN = qr/system|\bexec|popen|subprocess|spawn|child_process|\beval\b|\bqx|`/;
my %XVAL = map { $_ => 1 } qw(-a -d -E -I -L -n -P -s -J -R -S --arg-file --delimiter --max-lines --max-args
  --max-procs --max-chars --process-slot-var);
my %PVAL = map { $_ => 1 } qw(-j -P -S -a -d -E -I -n -N -L -s -C --jobs --sshlogin --arg-file --delimiter
  --colsep --max-args --max-lines --max-chars --joblog --results --tmpdir --workdir --env);
my $REDIR = qr/^\d*(?:<|<<<|>|>>|>\||&>|&>>|<>|<&|>&)$/;
my %ALWAYS = map { $_ => 1 } ("eval", "watch");  # quoted keys: hook-input-contract A1 greps for a bare one
sub strip { my $v = shift; $v =~ tr/"\x27\\`//d; $v =~ s/\$\(/ /g; return $v }
sub rec { push @REC, [@_]; $SEEN++ }
sub btick {  # text after an opening backtick -> (inner, index after the closing one)
  my ($s, $i) = @_; my ($n, $x) = (length $s, "");
  while ($i < $n) { my $c = substr($s, $i, 1);
    if ($c eq "\\" && $i + 1 < $n) { my $d = substr($s, $i + 1, 1); $x .= ($d =~ /[`\\\$]/ ? $d : "\\$d"); $i += 2; next }
    return ($x, $i + 1) if $c eq "`";
    $x .= $c; $i++ }
  $BAD = 1; return ($x, $n);
}
sub dq {  # double-quoted text (or an unquoted heredoc body when $open) -> (literal, index after, [substitutions])
  my ($s, $i, $d, $open) = @_; my ($n, $x, @subs) = (length $s, "");
  while ($i < $n) { my $c = substr($s, $i, 1);
    return ($x, $i + 1, \@subs) if $c eq "\"" && !$open;
    if ($c eq "\\" && $i + 1 < $n) { my $y = substr($s, $i + 1, 1);
      $x .= ($y =~ /[\$`"\\]/ ? $y : ($y eq "\n" ? "" : "\\$y")); $i += 2; next }
    if ($c eq "\$" && substr($s, $i + 1, 1) eq "(") { my ($t, $j) = lex($s, $i + 2, 1, $d + 1); push @subs, $t; $x .= "\$()"; $i = $j; next }
    if ($c eq "`") { my ($in, $j) = btick($s, $i + 1); my ($t) = lex($in, 0, 0, $d + 1); push @subs, $t; $x .= "\$()"; $i = $j; next }
    $x .= $c; $i++ }
  $BAD = 1 unless $open; return ($x, $n, \@subs);
}
sub word {  # one shell word -> ({raw, lit, q, subs}, index after); q: a non-empty quoted part
  my ($s, $i, $d) = @_; my ($n, $st) = (length $s, $i);
  my $w = {raw => "", lit => "", q => 0, subs => []};
  while ($i < $n) { my $c = substr($s, $i, 1);
    last if $c =~ /[ \t\r\n;&|()<>]/;
    if ($c eq "\\") { if ($i + 1 < $n) { my $y = substr($s, $i + 1, 1); $w->{lit} .= $y unless $y eq "\n" } $i += 2; next }
    if ($c eq "\x27") { my $e = index($s, "\x27", $i + 1);
      if ($e < 0) { $BAD = 1; $e = $n }
      my $x = substr($s, $i + 1, $e - $i - 1); $w->{lit} .= $x; $w->{q} = 1 if length $x; $i = $e + 1; next }
    if ($c eq "\$" && substr($s, $i + 1, 1) eq "\x27") { my ($j, $x) = ($i + 2, "");
      while ($j < $n && substr($s, $j, 1) ne "\x27") {
        if (substr($s, $j, 1) eq "\\" && $j + 1 < $n) { $x .= substr($s, $j + 1, 1); $j += 2 } else { $x .= substr($s, $j, 1); $j++ } }
      $BAD = 1 if $j >= $n; $w->{lit} .= $x; $w->{q} = 1 if length $x; $i = $j + 1; next }
    if ($c eq "\"") { my ($x, $j, $subs) = dq($s, $i + 1, $d, 0);
      $w->{lit} .= $x; $w->{q} = 1 if length $x; push @{$w->{subs}}, @$subs; $i = $j; next }
    if ($c eq "\$" && substr($s, $i + 1, 1) eq "(") { my ($t, $j) = lex($s, $i + 2, 1, $d + 1);
      push @{$w->{subs}}, $t; $w->{lit} .= "\$()"; $i = $j; next }
    if ($c eq "`") { my ($in, $j) = btick($s, $i + 1); my ($t) = lex($in, 0, 0, $d + 1);
      push @{$w->{subs}}, $t; $w->{lit} .= "\$()"; $i = $j; next }
    if ($c eq "\$" && substr($s, $i + 1, 1) eq "{") { my $e = index($s, "}", $i + 2);
      if ($e < 0) { $BAD = 1; $e = $n - 1 }
      $w->{lit} .= substr($s, $i, $e - $i + 1); $i = $e + 1; next }
    $w->{lit} .= $c; $i++ }
  $i = $n if $i > $n;
  $w->{raw} = substr($s, $st, $i - $st);
  return ($w, $i);
}
sub lex {  # tokens of shell text: {op} | word | {hd} (a heredoc, its body filled at the next newline)
  my ($s, $i, $closer, $d) = @_; my (@t, @pend); my ($n, $par) = (length $s, 0);
  if ($d > 8) { $BAD = 1; return (\@t, $n) }
  while ($i < $n) { my $c = substr($s, $i, 1);
    if ($c eq "\n") { push @t, {op => "\n"}; $i++;
      for my $h (@pend) { my $body = "";
        while ($i < $n) { my $e = index($s, "\n", $i);
          my $line = $e < 0 ? substr($s, $i) : substr($s, $i, $e - $i); $i = $e < 0 ? $n : $e + 1;
          my $cmp = $line; $cmp =~ s/^\t+// if $h->{strip};
          last if $cmp eq $h->{delim};
          $body .= "$line\n" }
        $h->{body} = $body }
      @pend = (); next }
    if ($c eq " " || $c eq "\t" || $c eq "\r") { $i++; next }
    if ($c eq "#") { my $e = index($s, "\n", $i); my $x = substr($s, $i, ($e < 0 ? $n : $e) - $i); $x =~ s/\s+$//;
      push @t, {cmt => $x}; $i = $e < 0 ? $n : $e; next }  # kept so the gate can pin a merge before its comment
    if ($c eq ")") { return (\@t, $i + 1) if $closer && $par == 0;
      $par-- if $par > 0; push @t, {op => ")"}; $i++; next }
    if ($c eq "(") { $par++; push @t, {op => "("}; $i++; next }
    pos($s) = $i;
    if ($s =~ /\G(\d*)(<<<|<<-|<<|<>|<&|>&|>>|>\||&>>|&>|<|>)/gc) { my ($fd, $op) = ($1, $2); $i = pos($s);
      my $tok = {raw => "$fd$op", lit => "$fd$op", q => 0, subs => []};
      if ($op eq "<<" || $op eq "<<-") {
        $i++ while $i < $n && substr($s, $i, 1) =~ /[ \t]/;
        my $w; ($w, $i) = word($s, $i, $d);
        my $h = {hd => 1, delim => $w->{lit}, strip => $op eq "<<-", qd => ($w->{raw} =~ /["\x27\\]/ ? 1 : 0), body => ""};
        push @t, $tok, $h; push @pend, $h; next }
      # A here-string's word is its own token, so `bash <<<"..."` keeps the quoted flag as `bash <<< "..."` does.
      if ($op eq "<<<") { push @t, $tok; next }
      if ($i < $n && substr($s, $i, 1) !~ /[\s;&|()<>]/) { my $w; ($w, $i) = word($s, $i, $d);
        $tok->{raw} .= $w->{raw}; $tok->{lit} .= $w->{lit}; push @{$tok->{subs}}, @{$w->{subs}} }
      push @t, $tok; next }
    if ($s =~ /\G(&&|\|\||;;|\|&|;|\||&)/gc) { push @t, {op => $1}; $i = pos($s); next }
    my $w; ($w, $i) = word($s, $i, $d); push @t, $w }
  $BAD = 1 if $closer;
  return (\@t, $i);
}
sub classify {  # gh pr merge|ready arguments -> (selector, repo, help, match-head-commit, [roles], -R without operand)
  my ($w) = @_; my ($sk, $rp, $sel, $repo, $help, $mhc, @role) = (0, 0, "", "", 0, 0);
  for my $i (0 .. $#$w) { my $x = $w->[$i]{lit}; my $r = "o";
    if ($sk) { if ($rp) { $repo = $x; $r = "R" } else { $r = "v" } ($sk, $rp) = (0, 0); push @role, $r; next }
    if ($x eq "-R" || $x eq "--repo" || $x =~ /^-[A-Za-z]*R$/) { ($sk, $rp, $r) = (1, 1, "r") }
    elsif ($x =~ /^--repo=(.*)$/s) { ($repo, $r) = ($1, "R=") }
    elsif ($x =~ /^-[A-Za-z]*R(.+)$/s) { ($repo, $r) = ($1, "R=") }
    elsif ($x =~ /^--match-head-commit(=?)/) { $mhc = 1; $sk = 1 unless $1; $r = "f" }
    elsif ($x =~ /^--(subject|body|body-file|author-email)$/ || $x =~ /^-[A-Za-z]*[tbFA]$/
           || $x =~ /^\d*(<|<<<|>|>>|>\||&>|&>>|<>)$/) { ($sk, $r) = (1, "f") }
    elsif (($x eq "--help" || $x eq "-h") && $w->[$i]{raw} eq $x) { ($help, $r) = (1, "h") }
    elsif ($x =~ /^(\d*[<>]|&>|-)/) { $r = "f" }
    elsif ($sel eq "") { ($sel, $r) = ($x, "s") }
    push @role, $r }
  return ($sel, $repo, $help, $mhc, \@role, $sk && $rp);
}
sub cmdidx { my ($w) = @_; my ($k, $wr) = (0, "");
  while ($k < @$w) { my $l = $w->[$k]{lit};
    if ($l =~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/ || $WRAP{$l}) { $wr = $l if $WRAP{$l}; $k++; next }
    if ($wr ne "" && $l =~ /^-/) { $k += ($WVAL{$wr} && $WVAL{$wr}{$l}) ? 2 : 1; next }
    if ($wr ne "" && $l =~ /^\d+(\.\d+)?[smhd]?$/) { $k++; next }
    last }
  return $k }
sub base { my $x = shift // ""; $x =~ s{.*/}{}; return $x }
# xutil(command, words after it) -> the kind of code xargs/parallel runs: "sh" for a shell or gh, "py" for an
# interpreter, 0 for any other utility (no utility: xargs runs echo, parallel runs each stdin line as a command).
sub xutil { my ($c, @a) = @_;
  my @u = @a[opnd(\@a, $c eq "xargs" ? \%XVAL : \%PVAL) .. $#a]; my $j = cmdidx(\@u);
  return $c eq "parallel" ? "sh" : 0 if $j >= @u;
  my $uc = base((split " ", $u[$j]{lit})[0] // "");
  return ($SHELL{$uc} || $uc eq "gh") ? "sh" : $INTERP{$uc} ? "py" : 0 }
sub is_exec {  # this segment runs a string as code: "sh" (shell code) or "py" (interpreter code), else 0
  my ($sg) = @_; my $w = $sg->{w}; my $k = cmdidx($w); return 0 if $k >= @$w;
  my $c = base($w->[$k]{lit});
  return "sh" if $ALWAYS{$c};
  my @a = @$w[$k + 1 .. $#$w];
  return xutil($c, @a) if $c eq "xargs" || $c eq "parallel";
  my $fl = $SHELL{$c} ? qr/^-[A-Za-z]*[cs][A-Za-z]*$/ : $INTERP{$c} ? qr/^-[A-Za-z]*[ceEp][A-Za-z]*$|^-$/ : undef;
  return 0 unless $fl;
  my $kind = $SHELL{$c} ? "sh" : "py";
  return $kind if @{$sg->{hd}} || grep { $_->{lit} =~ /^\d*<<</ } @a;
  return $kind if grep { $_->{lit} =~ $fl } @a;
  return (grep { $_->{lit} !~ /^-/ && $_->{lit} !~ /^(\d*[<>]|&>)/ } @a) ? 0 : $kind;
}
sub opnd {  # (words, value-taking options) -> index of the first operand; redirections and their targets skipped
  my ($a, $V) = @_; my $i = 0;
  while ($i < @$a) { my $l = $a->[$i]{lit};
    if ($l =~ $REDIR) { $i += 2; next }
    if ($l =~ /^(\d*[<>]|&>)/) { $i++; next }
    if ($l eq "--") { $i++; last }
    last if $l eq "-" || $l !~ /^[-+]./;
    $i += $V->{$l} ? 2 : 1 }
  while ($i < @$a) { my $l = $a->[$i]{lit}; last unless $l =~ /^(\d*[<>]|&>)/; $i += $l =~ $REDIR ? 2 : 1 }
  return $i }
sub stdin_code {  # a pipe stage that runs its stdin as code (fix round 3; R6 dissent: an executor found is added):
  # a shell or interpreter with no script operand (`-o pipefail` is an option value, not a script), an
  # interpreter whose inline code reads stdin and runs something, or xargs/parallel whose utility is a shell, an
  # interpreter or gh (no utility: xargs runs echo, parallel runs each stdin line as a command).
  # Returns the kind of code it runs ("sh" or "py", as is_exec), else 0.
  my ($sg) = @_; my $w = $sg->{w}; my $k = cmdidx($w); return 0 if $k >= @$w;
  my $c = base($w->[$k]{lit}); my @a = @$w[$k + 1 .. $#$w];
  return xutil($c, @a) if $c eq "xargs" || $c eq "parallel";
  if ($SHELL{$c}) { my %v = ("--rcfile" => 1, "--init-file" => 1);
    for my $x (@a) { $v{$x->{lit}} = 1 if $x->{lit} =~ /^[-+][A-Za-z]*[oO]$/ }
    my $i = opnd(\@a, \%v);
    return "sh" if grep { $_->{lit} =~ /^-[A-Za-z]*s[A-Za-z]*$/ } @a[0 .. $i - 1];  # -c's string is an operand
    return ($i < @a && $a[$i]{lit} ne "-") ? 0 : "sh" }
  return 0 unless $INTERP{$c};
  my $i = opnd(\@a, \%IVAL);
  if (grep { $_->{lit} =~ $ICODE{$c} } @a[0 .. $i - 1]) { return (grep { $_->{lit} =~ $STDIN && $_->{lit} =~ $RUN } @a) ? "py" : 0 }
  return ($i < @a && $a[$i]{lit} ne "-") ? 0 : "py";
}
sub segs { my ($t) = @_; my @it; my $cur = {w => [], hd => []};
  for my $k (@$t) {
    if (exists $k->{op}) { $cur->{after} = $k->{op};
      if (@{$cur->{w}} || @{$cur->{hd}}) { push @it, $cur }
      elsif (@it && ($it[-1]{paren} // "") eq ")" && $k->{op} !~ /^[()]$/) { $it[-1]{after} = $k->{op} }  # `) | bash`
      push @it, {paren => $k->{op}} if $k->{op} eq "(" || $k->{op} eq ")";
      $cur = {w => [], hd => []}; next }
    # A comment in an empty segment trails an earlier one (`gh pr merge 5\n# note`): a pin cannot go before it.
    if (exists $k->{cmt}) { if (@{$cur->{w}} || @{$cur->{hd}} || !@it) { $cur->{cmt} = $k->{cmt} } else { $it[-1]{lcmt} = 1 } next }
    if ($k->{hd}) { push @{$cur->{hd}}, $k } else { push @{$cur->{w}}, $k } }
  $cur->{after} = ""; push @it, $cur if @{$cur->{w}} || @{$cur->{hd}};
  return @it }
# pipes(@items) -> per item, the kind of code ("sh"/"py", as is_exec) a LATER stage of its pipeline runs from stdin,
# else 0 (fix round 3): a pipeline is one unit, a `( )` subshell, `{ }` group or if/for/while/until/select/case
# block counting as one of its stages. Each item sits only in its innermost open block; a block, once closed (or
# at the end, still open), is ONE member of its parent's current stage, so the work stays linear however many
# blocks are open (an unclosed `{ a | b; ` repeated, or non-shell code relexed as shell).
my %OPEN = ("{" => "}", if => "fi", for => "done", while => "done", until => "done", select => "done", case => "esac");
my %KEEP = map { $_ => 1 } qw(then do else elif ! time);
sub pipes { my @it = @_; my @pex = (0) x @it; my (@scm, @fr);
  my $isc = sub { my $n = shift; $scm[$n] //= stdin_code($it[$n]) || 0 };
  my $msc = sub { my $m = shift; ref $m ? $m->{sc} : $isc->($m) };
  my $mark = sub { my ($top, $kind) = @_; my @q = ($top);
    while (@q) { my $m = pop @q;
      if (!ref $m) { $pex[$m] = $kind if !$pex[$m] || $kind eq "py"; next }
      next if ($m->{mk} // "") eq "py" || ($m->{mk} // "") eq $kind; $m->{mk} = $kind; push @q, @{$m->{mem}} } };
  my $fin = sub { my $f = shift; my @g = @{$f->{st}}; my ($j, $kind) = (0, 0);
    for my $x (1 .. $#g) { my @k = grep { $_ } map { $msc->($_) } @{$g[$x]};
      ($j, $kind) = ($x, (grep { $_ eq "py" } @k) ? "py" : "sh") if @k }
    for my $x (0 .. $j - 1) { $mark->($_, $kind) for @{$g[$x]} }
    $f->{st} = [[]] };
  my $open = sub { push @fr, {close => shift, st => [[]], mem => []} };
  my $fold = sub { my $f = pop @fr; $fin->($f);
    my @k = grep { $_ } map { $msc->($_) } @{$f->{mem}}; $f->{sc} = @k ? ((grep { $_ eq "py" } @k) ? "py" : "sh") : 0;
    push @{$fr[-1]{st}[-1]}, $f; push @{$fr[-1]{mem}}, $f };
  my $close = sub { my $c = shift; $fold->() if @fr > 1 && $fr[-1]{close} eq $c };
  my $sep = sub { my $op = shift // "";
    if ($op =~ /^\|&?$/) { push @{$fr[-1]{st}}, [] } elsif ($op ne "") { $fin->($fr[-1]) } };
  $open->("");
  for my $n (0 .. $#it) { my $x = $it[$n];
    if (($x->{paren} // "") eq "(") { $open->(")"); next }
    if (($x->{paren} // "") eq ")") { $close->(")"); $sep->($x->{after}); next }
    for my $y (@{$x->{w}}) { last if $y->{q} || $y->{raw} ne $y->{lit}; my $l = $y->{lit};
      if ($l =~ /^(\}|fi|done|esac)$/) { $close->($l); next }
      if ($OPEN{$l}) { $open->($OPEN{$l}); next if $l eq "{"; last }
      last unless $KEEP{$l} }
    push @{$fr[-1]{st}[-1]}, $n; push @{$fr[-1]{mem}}, $n;
    $sep->($x->{after}) }
  $fold->() while @fr > 1;
  $fin->($fr[0]);
  return @pex }
# relex(text, kind, depth, \cd-state) — quoted text a string executor runs, analyzed as code. Shell code ("sh") is
# read like the top level, so the quoted text of its own commands is a mention (`bash -c 'grep "gh pr merge" f'`).
# Interpreter code ("py") is not shell: every quoted string in it counts as code, and nothing recognisable is a BAD.
sub relex {
  my ($text, $kind, $d, $st) = @_; my $before = $SEEN;
  my ($t) = lex($text, 0, 0, $d + 1); my $s2 = $$st; analyze($t, ($kind eq "py" ? "py" : 0), $d + 1, 0, \$s2);
  rec("BAD") if $kind eq "py" && $SEEN == $before }
sub apiscan {  # REST merge paths and GraphQL mutations in text a gh api / curl call sends
  my ($l, $st) = @_;
  while ($l =~ m{(?:repos/([^/\s]+/[^/\s]+)/)?pulls/([^/\s]+)/merge(?![[:alnum:]_-])}g) {
    my ($rp, $sl) = ($1 // "", $2); rec("API", $sl, $rp, ($sl =~ /^\d+$/ ? 0 : 1), $$st) }
  rec("GQL") if $l =~ $GQL }
# analyze(tokens, inherited executor kind (0 or "py"), depth, top level, \cd-state, inside a gh api/curl word)
sub analyze {
  my ($t, $ein, $d, $top, $st, $eapi) = @_; my @it = segs($t); my @stack; my @pex = pipes(@it);
  my ($last) = grep { !$_->{paren} } reverse @it;
  for my $n (0 .. $#it) { my $it = $it[$n];
    if ($it->{paren}) { if ($it->{paren} eq "(") { push @stack, $$st } elsif (@stack) { $$st = pop @stack } next }
    # Executor context is judged per segment (R6: quoted text given to any other command is a mention): this
    # segment is a listed executor, or a later stage of its pipeline runs stdin as code (`printf '...' | bash`).
    my $ex = $ein || is_exec($it) || $pex[$n] || 0;
    my $w = $it->{w}; my $k = cmdidx($w); my $cw = $k < @$w ? base($w->[$k]{lit}) : "";
    my $api = ($eapi || $cw =~ /^(curl|wget|http|https|xh)$/ || grep { $_->{lit} eq "api" } @$w) ? 1 : 0;
    for my $x (@$w) { for my $sub (@{$x->{subs}}) { my $s2 = $$st; analyze($sub, $ein, $d + 1, 0, \$s2, $api) } }
    for my $x (@$w) { relex($x->{lit}, $ex, $d, $st) if $x->{q} && $ex && strip($x->{lit}) =~ $CAND }
    # A heredoc body: code when an executor runs it; the request body of a gh api/curl call (`-F query=@- <<EOF`,
    # `"$(cat <<'EOF' ...)"`); else only its substitutions run, and only when its delimiter is unquoted.
    for my $h (@{$it->{hd}}) { next unless strip($h->{body}) =~ $CAND;
      if ($ex) { relex($h->{body}, $ex, $d, $st); next }
      apiscan($h->{body}, $st) if $api;
      if (!$h->{qd}) { my (undef, undef, $subs) = dq($h->{body}, 0, $d, 1);
        for my $sub (@$subs) { my $s2 = $$st; analyze($sub, $ein, $d + 1, 0, \$s2, $api) } } }
    for my $x (@$w) { apiscan($x->{lit}, $st) if !$x->{q} || $ex || $api }
    for my $j (0 .. $#$w - 1) {
      next unless $w->[$j]{lit} =~ /^pr$/i;
      # gh's pr-level repository flag may sit between `pr` and the verb (`gh pr -R o/r merge 5`).
      my ($m, $prr) = ($j + 1, "");
      while ($m < $#$w) { my $l = $w->[$m]{lit};
        if ($l eq "-R" || $l eq "--repo") { $prr = $w->[$m + 1]{lit}; $m += 2; next }
        if ($l =~ /^--repo=(.*)$/s || $l =~ /^-R(.+)$/s) { $prr = $1; $m++; next }
        last }
      next unless $m <= $#$w && $w->[$m]{lit} =~ /^(merge|ready)$/i; my $verb = lc $1;
      my ($sel, $repo, $help, $mhc, undef, $dangle) = classify([@$w[$m + 1 .. $#$w]]);
      $repo = $prr if $repo eq "";
      if ($repo eq "" && $j > $k + 1) { (undef, $repo) = classify([@$w[$k + 1 .. $j - 1]]) }
      if ($help) { $SEEN++; last }
      my $u = ($cw =~ /^(xargs|parallel)$/ || $sel =~ /[\$`{}\t\n]/ || $dangle
               || ($sel eq "" && ($$st eq "?" || $repo ne ""))) ? 1 : 0;
      my $lastf = ($top && $it == $last && !$it->{lcmt} && ($it->{after} eq "" || $it->{after} eq "\n")) ? 1 : 0;
      rec("INV", $verb, $sel, $repo, $u, $$st, $lastf, $mhc, $lastf ? ($it->{cmt} // "") : ""); last }
    if ($cw eq "cd" || $cw eq "pushd") {
      my ($tg) = grep { $_->{lit} !~ /^-[LPe@]+$/ } @$w[$k + 1 .. $#$w];
      if (!$tg || $tg->{lit} !~ /\S/ || $tg->{lit} eq "-" || $tg->{lit} =~ /[\$`*?\[\t\n]|^~[^\/]/) { $$st = "?" }
      else { my $p = $tg->{lit}; $p =~ s{^~(?=/|$)}{$ENV{HOME} // "~"}e;
        if ($p =~ m{^/}) { $$st = $p } elsif ($$st eq "") { $$st = $p } elsif ($$st ne "?") { $$st = "$$st/$p" } } }
    elsif ($cw eq "popd") { $$st = "?" }
    elsif (($cw eq "git" || $cw eq "gh") && grep { $_->{lit} =~ /^(switch|checkout|worktree)$/ } @$w) { $$st = "?" }
  }
}
if ($mode eq "gate") {
  $s =~ s/\\\n//g;  # N1/N3: join backslash-newline once; a plain newline stays a command separator
  exit 0 unless strip($s) =~ $CAND;
  my ($t) = lex($s, 0, 0, 0); my $st = ""; analyze($t, 0, 0, 1, \$st);
  rec("BAD") if $BAD;
  for my $r (@REC) { print join("\x1f", map { my $v = $_ // ""; $v =~ s/[\x1f\n]/ /g; $v } @$r), "\n" }
  exit 0;
}
my $b = $s; $b =~ s/\n\z//;
for my $line ($s eq "" ? () : length($b) ? split(/\n/, $b, -1) : ("")) {
  my ($t) = lex($line, 0, 0, 0); my @w = grep { exists $_->{raw} } @$t;
  my ($sel, $repo, $help, undef, $role) = classify(\@w);
  if ($mode eq "args") { print "$sel\t$repo\t$help\n" }
  elsif ($mode eq "strip") { print join(" ", map { $w[$_]{raw} } grep { $role->[$_] !~ /^(r|R|R=)$/ } 0 .. $#w), "\n" }
  elsif ($mode eq "repos") {
    for my $i (0 .. $#w) { my $r = $role->[$i];
      if ($r eq "r") { print(($i < $#w && $role->[$i + 1] eq "R") ? "R\t$w[$i + 1]{raw}\n" : "F\n") }
      elsif ($r eq "R=") { my $x = $w[$i]{raw}; print "R\t", ($x =~ /^--repo=(.*)$/s ? $1 : substr($x, index($x, "R") + 1)), "\n" } } }
}
