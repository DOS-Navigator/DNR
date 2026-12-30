(* VERSION.INC - generated content, reconstructed 2026-08-18.

   This file is normally PRODUCED by VERSION.PAS, which is a standalone
   generator program (not a unit) in this same directory. Its tail writes
   exactly the four Const lines below via Writeln, and VERSION.PAS itself
   declares the source values:

       VersionName = '1.51';
       VersionDate = 'April 19, 1999';
       VersionWord = $100 + 51;    which is 307, hex 0133

   So the values here are authoritative for DN 1.51, taken from this
   repository's own source rather than from any external fork.

   Consumers: DN.PAS, DNUTIL.PAS, DRIVERS.PAS, GAUGES.PAS.
   VersionWord is assigned to a plain word (GAUGES.PAS: Vversion).

   Paren-star comment on purpose: brace comments end at the first
   close-brace, so quoted braces would leak text into live code. *)

  Const
     { The release of DOS Navigator Revived. dn_win.rc and dn.manifest say it again, and the tag of a release
       is v and this; the tests and the release workflow compare them. VersionName and VersionDate are those
       of the DOS Navigator it comes from, and part of the files it saves. }
     DnrVersion  ='1.54.0';
     VersionName ='1.51';
     VersionDate ='April 19, 1999';
     VersionWord = $0133;
