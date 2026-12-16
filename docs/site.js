const $ = id => document.getElementById(id);
const motion = matchMedia("(prefers-reduced-motion: no-preference)");

// Interpolate contour lines between the two ridges.
for (let i = 1; i <= 38; i++) {
  const t = i / 38;
  const line = document.createElementNS("http://www.w3.org/2000/svg", "path");
  line.setAttribute("d", "M0 " + (205+138*t) + " C" + (360+94*t) + " " + (446-402*t)
    + " " + (1060-326*t) + " " + (200+460*t) + " " + "1440 " + (28+102*t));
  $("contours").append(line);
}

// Illustrative values only. The website never samples the visitor's Mac.
const stages = [
  {capacity:"실행 2", memory:"6.4 GB", jobs:["실행 중","실행 중","다음 묶음"],
    note:"다음 묶음이 준비되면 바로 시작할 수 있어요.",
    points:[26,31,26,21,24,16,27,31,37,30,31,24,29,16,18,22,19,25,24,21]},
  {capacity:"대기 1", memory:"0.6 GB", jobs:["실행 중","실행 중","대기 중"],
    note:"기존 작업은 계속 실행하고 새 작업은 기다려요.",
    points:[24,16,27,31,37,30,31,24,30,34,31,45,40,48,53,64,60,68,72,70]},
  {capacity:"실행 1", memory:"3.7 GB", jobs:["완료","완료","실행 중"],
    note:"안정된 상태를 세 번 확인한 뒤 한 개부터 시작해요.",
    points:[53,64,60,68,72,70,75,68,60,59,52,43,48,44,37,42,39,36,39,35]}
];
function plot(points) {
  const path = points.map((y,i) => {
    if (!i) return "M5 " + y;
    const x = 5 + (410*i)/(points.length-1);
    return "C" + (x-11) + " " + points[i-1] + " " + (x-11) + " " + y + " " + x + " " + y;
  }).join(" ");
  $("curve").setAttribute("d",path);
  $("area").setAttribute("d",path + " V84 H5Z");
  $("tip").setAttribute("cy",points[points.length-1]);
}
let frame, current = stages[0].points;
function changeStage(index) {
  const state = stages[index];
  document.querySelector(".demo").dataset.state = index;
  ["capacity","memory","note"].forEach(id => $(id).textContent = state[id]);
  document.querySelectorAll("#jobs span").forEach((span,i) => {
    span.textContent = state.jobs[i];
    span.classList.toggle("idle", state.jobs[i] !== "실행 중");
  });
  cancelAnimationFrame(frame);
  const from = current;
  const start = performance.now();
  function animate(now) {
    const t = motion.matches ? Math.min(1,(now-start)/420) : 1;
    current = from.map((v,i) => state.points[i] + (v-state.points[i]) * (1-t)**3);
    plot(current);
    if (t < 1) frame = requestAnimationFrame(animate);
  }
  animate(start);
}
function bind(group, select) {
  const buttons = document.querySelectorAll(group + " button");
  buttons.forEach((button,index) => button.addEventListener("click",() => {
    buttons.forEach(other => other.setAttribute("aria-pressed", String(button === other)));
    select(index,button);
  }));
}
bind(".switch", changeStage);
changeStage(0);
bind(".selector", (_,button) => {
  const name = button.dataset.image;
  $("screen").src = $("full").href = name + ".png";
  $("screen").alt = "YEOYU " + button.querySelector("span").textContent + " 화면";
  $("screen").classList.toggle("compact", ["tools","orca"].includes(name));
});
$("copy").addEventListener("click",async () => {
  try {
    await navigator.clipboard.writeText($("commands").textContent);
    $("copy").textContent = "복사됨";
  } catch {
    const range = document.createRange();
    range.selectNodeContents($("commands"));
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    $("copy").textContent = "선택됨 · ⌘C";
  }
  setTimeout(() => $("copy").textContent = "명령 복사",2400);
});
