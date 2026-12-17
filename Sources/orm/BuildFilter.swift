// The host runs the same fixed awk program for each adapter. Only the exit
// status is consumed. The text is data on stdin, never interpolated or run.
extension GuardSource {
  static let selectionProgram = #"""
    function flushWord() {
      if (started) { words[++n]=word; word=""; started=0 }
    }
    function heavy(    i,j,tool,a,b) {
      i=1
      while (i<=n) {
        if (words[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || words[i] ~ /^(command|exec|time)$/) i++
        else if (words[i] ~ /^(.*\/)?env$/) {
          i++
          while (i<=n && (words[i]=="-i" || words[i]=="-u")) i+=(words[i]=="-u" ? 2 : 1)
        } else break
      }
      if (i>n) return 0
      tool=words[i++]; sub(/^.*\//,"",tool)
      for (j=i;j<=n && words[j]!="--";j++) {
        if (words[j] ~ /^(--help|--version)$/) return 0
        if (tool=="xcodebuild" && words[j] ~ /^-(help|version|list|showsdks|showBuildSettings)$/) return 0
        if (tool=="make" && words[j] ~ /^(-n|--dry-run|--just-print|--recon)$/) return 0
      }
      if (tool ~ /^(npm|pnpm|yarn|bun)$/) {
        while (i<=n) {
          if (words[i] ~ /^(-C|--prefix|--dir|--filter|-F|--workspace|-w|workspace|--cwd)$/) i+=2
          else if (words[i] ~ /^(--(filter|prefix|dir|workspace|cwd)=.+|-r|--recursive|--silent|--workspaces)$/) i++
          else break
        }
        if (words[i]=="run" || words[i]=="run-script") i++
        if (words[i]=="exec" || (tool=="pnpm" && words[i]=="dlx")) { i++; tool=words[i++] }
        else return (words[i]=="t" || words[i] ~ /^(build|test)(:[[:alnum:]_.:-]+)?$/ || (tool=="npm" && words[i]=="ci"))
      }
      if (tool=="npx") { if (words[i]=="--yes" || words[i]=="-y") i++; tool=words[i++] }
      a=words[i]; b=words[i+1]
      if (tool ~ /^(make|xcodebuild|pytest|jest|vitest|ctest|ninja|tsc)$/) return 1
      if (tool=="cargo" && a ~ /^\+/) a=b
      if (tool ~ /^(swift|go|cargo)$/) return (a=="test" || a=="build" || (tool=="cargo" && a ~ /^(check|bench|clippy)$/))
      if (tool ~ /^(python|python3)$/) return (a=="-m" && b=="pytest")
      if (tool=="vite") return a=="build"
      if (tool=="playwright") return a=="test"
      if (tool=="cmake") return a=="--build"
      if (tool=="mvn" || tool=="mvnw") {
        for (j=i;j<=n;j++) if (words[j] ~ /^(test|package|verify|compile|install)$/) return 1
      }
      if (tool=="gradle" || tool=="gradlew") {
        for (j=i;j<=n;j++)
          if (words[j] ~ /(^|:)(build|check|test|assemble|bundle|compile|connected)([A-Z][a-zA-Z0-9]*)?$/) return 1
      }
      if (tool=="docker" && (a=="build" || (a=="buildx" && b=="build"))) return 1
      if ((tool=="docker" && a=="compose") || tool=="docker-compose") {
        if (tool=="docker") i++
        while (i<=n && words[i] ~ /^(-f|--file|--profile|-p|--project-name)$/) i+=2
        if (words[i]=="build") return 1
        if (words[i]=="up") for (j=i+1;j<=n;j++) if (words[j]=="--build") return 1
      }
      return 0
    }
    function finish(    k) {
      flushWord()
      if (n && heavy()) { found=1; exit }
      for (k in words) delete words[k]
      n=0
    }
    BEGIN { single=sprintf("%c",39) }
    {
      if (delimiter!="") {
        line=$0
        if (stripTabs) sub(/^\t+/,"",line)
        if (line==delimiter) delimiter=""
        next
      }
      for (pos=1;pos<=length($0);pos++) {
        ch=substr($0,pos,1)
        if (ch=="\\" && q!=single) {
          if (pos==length($0)) next
          word=word substr($0,++pos,1); started=1
        } else if (q!="") {
          if (ch==q) q=""
          else word=word ch
        } else if (ch=="\"" || ch==single) { q=ch; started=1 }
        else if (ch=="#" && !started) break
        else if (ch=="<" && substr($0,pos,2)=="<<" && substr($0,pos,3)!="<<<" && (pos==1 || substr($0,pos-1,1)!="<")) {
          flushWord()
          stripTabs=(substr($0,pos+2,1)=="-")
          tail=substr($0,pos+2+stripTabs)
          sub(/^[[:blank:]]*/,"",tail)
          if (substr(tail,1,1)==single || substr(tail,1,1)=="\"") tail=substr(tail,2)
          if (match(tail,/^[a-zA-Z_][a-zA-Z_0-9]*/)) delimiter=substr(tail,1,RLENGTH)
          pos++
        }
        else if (ch ~ /[;&|()]/) finish()
        else if (ch ~ /[[:space:]]/) flushWord()
        else { word=word ch; started=1 }
      }
      if (q=="") finish()
      else word=word "\n"
    }
    END { exit !found }
    """#
}
