#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <limits>

namespace cx_particle {
// Same column-major projection and affine view bytes used by the CX shader.
// Only the lateral homogeneous clip planes can reject a whole range here.
class ViewCull {
public:
 using Matrices=std::array<float,32>;
 using Point=std::array<float,3>;

 static bool supported(float value){
  // Keep all possible shader intermediates comfortably in finite f32 range.
  return std::isfinite(value)&&std::abs(value)<=1048576.0f;
 }

 explicit ViewCull(const Matrices& matrices){
  if(!std::all_of(matrices.begin(),matrices.end(),supported))return;
  const auto* projection=matrices.data();
  const auto* view=projection+16;
  for(std::size_t side=0;side<planes.size();++side){
   auto& plane=planes[side];
   const auto axis=side/2;
   const double sign=side%2?-1.0:1.0;
   for(std::size_t column=0;column<4;++column){
    for(std::size_t row=0;row<3;++row){
     const double lateral=projection[row*4+axis];
     const double w=projection[row*4+3];
     const double v=view[column*4+row];
     plane.equation[column]+=(sign*lateral-w)*v;
     plane.magnitude[column]+=(std::abs(lateral)+std::abs(w))*std::abs(v);
    }
   }
   // The shader passes a view-space W of 1 into the projection.
   plane.equation[3]+=sign*projection[12+axis]-projection[15];
   plane.magnitude[3]+=std::abs(projection[12+axis])+std::abs(projection[15]);
  }
  ready=true;
 }

 bool outside_lateral(const Point& minimum,const Point& maximum)const{
  if(!ready)return false;
  std::array<double,3> absolute{};
  for(std::size_t axis=0;axis<3;++axis){
   if(!supported(minimum[axis])||!supported(maximum[axis])||minimum[axis]>maximum[axis])return false;
   absolute[axis]=std::max(std::abs(minimum[axis]),std::abs(maximum[axis]));
  }
  for(const auto& plane:planes){
   double closest=plane.equation[3],magnitude=plane.magnitude[3];
   for(std::size_t axis=0;axis<3;++axis){
    const double coefficient=plane.equation[axis];
    closest+=coefficient*(coefficient>=0?minimum[axis]:maximum[axis]);
    magnitude+=plane.magnitude[axis]*absolute[axis];
   }
   // Bound the shader's two f32 dot stages and the clip comparison. Sum
   // absolute products before cancellation and reserve room for flush to zero.
   constexpr double roundoff=64.0*std::numeric_limits<float>::epsilon();
   if(closest>0.000001+roundoff*magnitude)return true;
  }
  return false;
 }

private:
 struct Plane {
  std::array<double,4> equation{};
  std::array<double,4> magnitude{};
 };
 std::array<Plane,4> planes{};
 bool ready=false;
};
} // namespace cx_particle
