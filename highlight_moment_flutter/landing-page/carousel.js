// 轮播图功能
document.addEventListener('DOMContentLoaded', () => {
  const track = document.querySelector('.carousel-track');
  const dots = document.querySelectorAll('.carousel-dot');
  const slides = document.querySelectorAll('.carousel-slide');
  
  if (!track || slides.length === 0) return;
  
  let currentIndex = 0;
  const totalSlides = slides.length;
  
  // 切换到指定幻灯片
  function goToSlide(index) {
    currentIndex = index;
    track.style.transform = `translateX(-${index * 100}%)`;
    
    // 更新指示点
    dots.forEach((dot, i) => {
      dot.classList.toggle('active', i === index);
    });
  }
  
  // 下一张
  function nextSlide() {
    goToSlide((currentIndex + 1) % totalSlides);
  }
  
  // 点击指示点切换
  dots.forEach((dot, index) => {
    dot.addEventListener('click', () => goToSlide(index));
  });
  
  // 自动轮播（3秒）
  setInterval(nextSlide, 3000);
});