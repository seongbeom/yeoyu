const $ = id => document.getElementById(id);
const english = document.documentElement.lang === "en";
const motion = matchMedia("(prefers-reduced-motion: no-preference)");

// Illustrative values only. The website never samples the visitor's Mac.
const stages = [
  {time:0, memory:"6.4 GB", cpu:56,
   ko:["보류 0",["실행 중","요청 전","요청 전"],"Claude Code가 iOS 앱을 빌드합니다. 아직 다른 두 작업은 시작 전입니다."],
   en:["0 deferred",["Running","Not requested","Not requested"],"Claude Code is building the iOS app. The other two jobs have not requested a start yet."]},
  {time:9, memory:"0.6 GB", cpu:96,
   ko:["보류 1",["CPU 우선순위 ↓","시작 보류","자동 대기"],"빌드는 계속됩니다. Codex는 다시 요청해야 하고, 셸은 여유가 생기면 자동으로 시작합니다."],
   en:["1 deferred",["CPU priority ↓","Deferred","Waiting"],"The build continues. Codex must retry. The shell waits for capacity."]},
  {time:32, memory:"3.7 GB", cpu:68,
   ko:["대기 해제",["우선순위 복원","재요청 필요","실행 시작"],"메모리 압력이 낮아져 빌드 우선순위를 복원하고 대기하던 셸 작업을 시작합니다."],
   en:["Resumed",["Restored","Retry needed","Started"],"Build priority returns to normal. The shell job starts. Codex still needs to retry."]},
  {time:45, memory:"5.1 GB", cpu:61,
   ko:["보류 0",["빌드 완료","재요청 허용","실행 중"],"빌드가 끝났습니다. Codex가 다시 보낸 테스트 요청을 허용합니다. 실행 여부는 도구가 결정합니다."],
   en:["0 deferred",["Complete","Retry allowed","Running"],"The build finished. Codex retried and got permission. The tool decides whether to run the test."]}
];
const demo = document.querySelector(".demo");
const ticks = [...document.querySelectorAll(".switch button")];
const track = [16,19,22,20,27,33,45,52,67,74,72,74,70,66,69,72,68,67,64,67,66,60,57,61,55,56,51,54,52,46,45,42,43,45,39,36,34,38,35,37,35,32,31,27,30,29];
const path = track.map((y,i) => (i ? "L" : "M") + (i*10) + " " + y).join(" ");
$("curve").setAttribute("d",path);
$("area").setAttribute("d",path + " V84 H0Z");
let timer, position = 1;
function changeStage(index) {
  position = index;
  const state = stages[index];
  const [capacity,jobs,note] = state[english ? "en" : "ko"];
  demo.dataset.state = index;
  demo.style.setProperty("--progress", (state.time / 45 * 100) + "%");
  demo.style.setProperty("--point", (track[state.time] / 84 * 100) + "%");
  $("elapsed").textContent = "00:" + String(state.time).padStart(2,"0");
  $("capacity").textContent = capacity;
  $("cpu").textContent = state.cpu + "%";
  $("memory").textContent = state.memory;
  $("note").textContent = note;
  document.querySelectorAll("#jobs span").forEach((span,i) => span.textContent = jobs[i]);
  ticks.forEach((button,i) => button.setAttribute("aria-pressed",String(i === index)));
}
function stop() {
  clearInterval(timer);
  timer = null;
  $("play").textContent = english ? "▶ Play" : "▶ 재생";
}
function play() {
  if (position === stages.length-1) changeStage(0);
  $("play").textContent = english ? "Ⅱ Pause" : "Ⅱ 정지";
  timer = setInterval(() => {
    changeStage(position + 1);
    if (position === stages.length-1) stop();
  }, 3300);
}
$("play").addEventListener("click",() => timer ? stop() : play());
ticks.forEach((button,index) => button.addEventListener("click",() => {
  stop();
  changeStage(index);
}));
document.addEventListener("visibilitychange", () => { if (document.hidden) stop(); });
motion.addEventListener("change",stop);
changeStage(motion.matches ? 0 : 1);
if (motion.matches && !document.hidden) play();
function bind(group, select) {
  const buttons = document.querySelectorAll(group + " button");
  buttons.forEach((button,index) => button.addEventListener("click",() => {
    buttons.forEach(other => other.setAttribute("aria-pressed", String(button === other)));
    select(index,button);
  }));
}

bind(".selector", (_,button) => {
  const name = button.dataset.image;
  $("screen").src = $("full").href = name + ".png";
  $("caption").textContent = button.dataset.caption;
  $("screen").alt = "YEOYU " + button.textContent + (english ? ". " : " 화면. ") + button.dataset.caption;
});
bind(".steps", (_, button) => {
  const file = button.dataset.image + ".png";
  $("zoom").dataset.spot = button.dataset.spot;
  $("stepImage").src = $("zoom").href = file;
  $("stepImage").alt = button.querySelector("b").textContent;
});
const copyLabel = $("copy").textContent;
$("copy").addEventListener("click",async () => {
  try {
    await navigator.clipboard.writeText($("commands").textContent);
    $("copy").textContent = english ? "Copied" : "복사됨";
  } catch {
    const range = document.createRange();
    range.selectNodeContents($("commands"));
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    $("copy").textContent = english ? "Selected · ⌘C" : "선택됨 · ⌘C";
  }
  setTimeout(() => $("copy").textContent = copyLabel,2400);
});
