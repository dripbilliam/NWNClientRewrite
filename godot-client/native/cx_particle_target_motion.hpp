namespace cx_motion {
using resident::add;
using resident::subtract;

V3 scaled(const V3& v,float factor){return {v[0]*factor,v[1]*factor,v[2]*factor};}
float dot(const V3& a,const V3& b){return (a[0]*b[0]+a[1]*b[1])+a[2]*b[2];}
V3 unit(const V3& v){
 const auto squared=dot(v,v);
 return squared>0?scaled(v,1.0f/std::sqrt(squared)):V3{};
}
V3 nearest_on_segment(const V3& a,const V3& b,const V3& point){
 const auto span=subtract(b,a);
 const auto squared=dot(span,span);
 return squared>0?add(a,scaled(span,std::clamp(dot(subtract(point,a),span)/squared,0.0f,1.0f))):a;
}
// Stock P2P callbacks use a carried start for wind and the original
// position for the contact segment. Neither loop skips stopped records.
V3 target_start(Particle& p,const Emitter& e,const Q4& turn,bool gravity){
 auto start=p.position10;
 if(e.flags&0x40){
  start=add(resident::rotate(turn,subtract(start,e.previous19c)),e.position1e0);
  p.velocity58=resident::rotate(turn,p.velocity58);
 }
 // Gravity 0x14006759b..0x140067850 rotates through the saved reference
 // and then the source. The two translations can both run, in this order.
 if(gravity&&e.source.present&&(e.flags&0x500)){
  auto inverse=e.referenceQuaternion118;
  inverse[0]=-inverse[0];
  const auto orient=[&](const V3& v){
   return resident::rotate(e.source.quaternion,resident::rotate(inverse,v));
  };
  const auto carry_from=[&](const V3& origin){
   const auto shift=subtract(origin,e.reference10c);
   const auto offset=orient(subtract(start,e.reference10c));
   start=add(add(offset,shift),e.reference10c);
   p.trail64=add(p.trail64,shift);
   p.velocity58=orient(p.velocity58);
  };
  if((e.flags&0x140)==0x100)carry_from(e.source.position);
  if(e.flags&0x400)carry_from(e.position1e0);
 }
 return start;
}

void finish_move(Particle& particle,const V3& next,float gravity,float delta){
 for(size_t j=0;j<3;++j)
  particle.position10[j]=next[j]+(particle.inheritedSpeed20*particle.inheritedDirection24[j])*delta;
 particle.velocity58[2]-=gravity;
 particle.inheritedSpeed20=(1.0f-delta)*particle.inheritedSpeed20;
 if(particle.inheritedSpeed20<0)particle.inheritedSpeed20=-particle.inheritedSpeed20;
}

// Authored point-to-point bounce follows the reference implementation's contact
// extension and landing response. See CX-LICENSE.txt for the MIT notice.
void target_contact(const Emitter& emitter,Particle& particle,const V3& previous,Services& services){
 services.clear_hit();
 if(!(emitter.flags&16))return;
 auto contact=particle.position10;
 if(emitter.chunk&&emitter.sizeStart>0)
  contact=add(contact,scaled(subtract(contact,previous),emitter.sizeStart));
 V3 normal{};
 if(!services.collide(&particle,previous,contact,normal))return;
 const auto projection=dot(normal,particle.velocity58);
 for(size_t j=0;j<3;++j)
  particle.velocity58[j]=((normal[j]*-2.0f)*projection+particle.velocity58[j])*emitter.bounceCoefficient;
 particle.position10=add(contact,scaled(normal,0.005f));
 if(dot(particle.velocity58,particle.velocity58)<0.5f){
  particle.stopped70=1;
  particle.quaternion34=resident::rotation_arc({0,0,1},normal);
  particle.direction4c=normal;
  particle.position10=add(particle.position10,scaled(normal,0.02f));
 }
 if(emitter.chunk)particle.position10=add(particle.position10,scaled(normal,emitter.sizeStart));
}

void move(Emitter& emitter,Pool& pool,float delta,Services& services){
 if(!(emitter.flags&1)){standard(emitter,pool,delta,services);return;}
 const auto& target=emitter.target;
 // A missing live reference has no safe position to sample. An empty
 // Gravity list can still commit the reference without reading the target.
 if(!target.identity&&!pool.active.empty())return;
 auto previous=emitter.previousQuaternion178;
 previous[0]=-previous[0];
 const auto turn=multiply(emitter.quaternion1d0,previous);
 const float gravity=(emitter.mass*9.81f)*delta;
 const bool wind=(emitter.flags&4)!=0;
 if(emitter.flags&2){
  // 0x140066940. Only the emitter transform is inherited here. The curve
  // uses an upper cap, including for negative (indefinite) lifetimes.
  const auto origin=emitter.position1e0;
  const V3 axis{emitter.basis140[6],emitter.basis140[7],emitter.basis140[8]};
  const auto first=add(origin,scaled(axis,target.bezier2));
  const auto second=add(target.position,scaled(axis_z(target.orientation),target.bezier3));
  for(auto* particle:pool.active){
   const auto previous_position=particle->position10;
   const auto start=target_start(*particle,emitter,turn,false);
   auto ballistic=add(start,scaled(particle->velocity58,delta));
   if(wind)ballistic=add(ballistic,services.wind(start,delta));
   const float t=emitter.lifeExp==0?1.0f:std::min(particle->age/emitter.lifeExp,1.0f);
   const float u=1.0f-t,cube=t*t*t;
   const auto curve=add(add(add(scaled(first,3.0f*t*u*u),scaled(origin,u*u*u)),
                            scaled(second,3.0f*t*t*u)),scaled(target.position,cube));
   const float weight=std::pow(cube,target.combine_time);
   // A negative lifetime can extrapolate indefinitely. Even a finite
   // weight can overflow the blend. Keep invalid coordinates out of the
   // collision service and shared draw buffer, preserving finite results.
   auto next=add(scaled(curve,weight),scaled(ballistic,1.0f-weight));
   if(!std::isfinite(dot(next,next)))
    next=target.position;
   finish_move(*particle,next,gravity,delta);
   target_contact(emitter,*particle,previous_position,services);
  }
  return;
 }

 const float arrival=target.threshold*target.threshold;
 float keep=1.0f;
 bool have_drag=false;
 for(auto* particle:pool.active){
  const auto previous_position=particle->position10;
  const auto start=target_start(*particle,emitter,turn,true);
  auto next=add(start,scaled(particle->velocity58,delta));
  if(wind)next=add(next,services.wind(start,delta));
  const auto to_target=subtract(target.position,start);
  // 0x14006794c exits the callback. Arriving later on the segment below
  // expires this record but still completes the movement and contact.
  if(dot(to_target,to_target)<=arrival){particle->age=emitter.lifeExp;return;}
  if(!have_drag){
   keep=std::pow(target.drag,delta);
   if(!std::isfinite(keep))keep=delta>0?0.0f:1.0f;
   have_drag=true;
  }
  const auto push=scaled(scaled(resident::normalize(to_target),target.gravity),delta);
  next=add(next,scaled(push,delta));
  particle->velocity58=add(scaled(particle->velocity58,keep),push);
  const auto moved=subtract(next,start);
  if(moved!=V3{})particle->direction4c=resident::normalize(moved);
  const auto miss=subtract(target.position,nearest_on_segment(start,next,target.position));
  if(dot(miss,miss)<=arrival)particle->age=emitter.lifeExp;
  finish_move(*particle,next,gravity,delta);
  target_contact(emitter,*particle,previous_position,services);
 }
 // Gravity commits this reference even for an empty list. Both origins
 // use the owner's orientation. Detached sources have no valid rotation.
 if(emitter.source.present&&(emitter.flags&0x500)){
  emitter.reference10c=(emitter.flags&0x100)?emitter.source.position:emitter.position1e0;
  emitter.referenceQuaternion118=emitter.source.quaternion;
 }
}

V3 perpendicular(const V3& v){
 const auto x=std::abs(v[0]),y=std::abs(v[1]),z=std::abs(v[2]);
 const V3 axis=x<=y&&x<=z?V3{1,0,0}:y<=z?V3{0,1,0}:V3{0,0,1};
 return unit(cross(v,axis));
}
Q4 arc(const V3& previous_direction,const V3& current_direction){
 const auto cosine=dot(previous_direction,current_direction);
 if(cosine>=1.0f-1e-6f)return {1,0,0,0};
 if(cosine<=-1.0f+1e-6f){
  const auto axis=perpendicular(previous_direction);
  return {0,axis[0],axis[1],axis[2]};
 }
 const auto axis=cross(previous_direction,current_direction);
 const float scale=std::sqrt(2.0f*(1.0f+cosine));
 return {scale*0.5f,axis[0]/scale,axis[1]/scale,axis[2]/scale};
}
float jitter(float radius,Services& services){
 const auto range=cvtt(radius*100.0f);
 if(range<=0)return 0.0f;
 const auto sign=(services.random()&1)!=0?1.0f:-1.0f;
 return sign*static_cast<float>(remainder(services.random(),range))*0.01f;
}
void displace_bolt(Pool& pool,size_t lo,size_t hi,const V3& first,const V3& second,float radius,float scale,Services& services){
 // Use the actual inclusive endpoints. For even populations, a symmetric
 // index/span pair can point one past the last particle.
 if(hi-lo<=1)return;
 const size_t middle=lo+(hi-lo)/2;
 auto position=scaled(add(pool.active[lo]->position10,pool.active[hi]->position10),0.5f);
 if(radius>=0.01f){
  position=add(position,scaled(first,jitter(radius,services)*scale));
  position=add(position,scaled(second,jitter(radius,services)*scale));
 }
 pool.active[middle]->position10=position;
 displace_bolt(pool,lo,middle,first,second,radius,scale,services);
 displace_bolt(pool,middle,hi,first,second,radius,scale,services);
}
void seal_bolt(Emitter& emitter,const V3& span){
 auto& target=emitter.target;
 target.previous_bolt_origin=emitter.position1e0;
 target.previous_bolt_span=span;
 target.bolt_ready=true;
}
// Stock's symmetric routine would index one beyond the active list on an
// even count. Keep the bounded pinned-chain behavior for those assets only.
void even_bolt(Emitter& emitter,Pool& pool,bool count_changed,Services& services){
    auto& target=emitter.target;
    const size_t count=pool.active.size();
 const auto span=subtract(target.position,emitter.position1e0);
 const auto length=std::sqrt(dot(span,span));
 const auto old_length=std::sqrt(dot(target.previous_bolt_span,target.previous_bolt_span));
 if(target.bolt_ready&&!count_changed&&target.bolt_elapsed<=target.bolt_delay&&old_length>0&&length>0){
  const auto direction=scaled(span,1.0f/length);
  const auto turn=arc(scaled(target.previous_bolt_span,1.0f/old_length),direction);
  // Rotate about the previous origin, stretching just the component along
  // the bolt so its endpoint stays attached as the target moves nearer/farther.
  for(auto* particle:pool.active){
   const auto relative=resident::rotate(turn,subtract(particle->position10,target.previous_bolt_origin));
   const auto stretch=scaled(direction,dot(relative,direction)*(length/old_length-1.0f));
   particle->position10=add(emitter.position1e0,add(relative,stretch));
  }
  pool.active.back()->position10=target.position;
  seal_bolt(emitter,span);
  return;
 }
 target.bolt_elapsed=0;
 for(auto* particle:pool.active)particle->position10=emitter.position1e0;
 pool.active.front()->position10=spawn_position(emitter,emitter.source.adjustedScale,services);
 pool.active.back()->position10=target.position;
 const auto axis=unit(subtract(pool.active.front()->position10,target.position));
 if(count>2&&dot(axis,axis)>0){
  const auto first=perpendicular(axis);
  const auto second=cross(axis,first);
  displace_bolt(pool,0,count-1,first,second,target.bolt_radius,emitter.source.adjustedScale,services);
  const auto spacing=length/static_cast<float>(count)*0.5f;
  for(size_t n=1;n+1<count&&spacing>=0.01f;++n)
   pool.active[n]->position10=add(pool.active[n]->position10,scaled(first,jitter(spacing,services)*target.part_scale*target.zigzag));
 }
 seal_bolt(emitter,span);
}

// 0x140062460. Both terminal calls at width zero write the same point.
// Skipping either would change its displacement and every later random draw.
template<class Draws>
struct BoltSubdivision {
    Particle* const* points;
    Draws& service;
    V3 b,c;
    int32_t range;
    float owner_scale;

    void offset(V3& position,const V3& axis)const{
        const bool positive=(service.random()&1)!=0;
        if(!range)return;
        const float amount=static_cast<float>(remainder(service.random(),range))*0.01f;
        for(size_t j=0;j<3;++j){
            const float component=positive?axis[j]:-axis[j];
            position[j]+=(component*amount)*owner_scale;
        }
    }
    void split(size_t center,size_t width)const{
        auto midpoint=scaled(add(points[center+width]->position10,points[center-width]->position10),0.5f);
        offset(midpoint,b);
        offset(midpoint,c);
        points[center]->position10=midpoint;
        if(width==1){
            for(int pass=0;pass<2;++pass){
                midpoint=scaled(add(midpoint,midpoint),0.5f);
                offset(midpoint,b);
                offset(midpoint,c);
                points[center]->position10=midpoint;
            }
            return;
        }
        if(!width)return;
        const auto half=width/2;
        split(center-half,half);
        split(center+half,half);
    }
};

void age_bolt(const Emitter& emitter,Pool& pool,float delta){
    for(auto* particle:pool.active){
        if(particle->age==particle->field48){particle->age=0;particle->field48=0;}
        particle->age+=delta;
        if(emitter.renderMode1a8==6&&emitter.blurLength>0)
            blur(*particle,std::min(delta,emitter.blurLength)/emitter.blurLength);
    }
}

template<class Draws>
void move_bolt(Emitter& emitter,Pool& pool,Draws& services){
    auto& target=emitter.target;
    const auto count=pool.active.size();
    const float owner_scale=emitter.source.present?emitter.source.adjustedScale:1.0f;
    // 0x140065707. Only the rotation branch updates the reference pose.
    if(!(target.bolt_elapsed>target.bolt_delay)){
        const auto span=subtract(target.position,emitter.position1e0);
        const auto turn=resident::rotation_arc(target.previous_bolt_span,span);
        for(auto* particle:pool.active){
            const auto offset=subtract(particle->position10,target.previous_bolt_origin);
            particle->position10=add(resident::rotate(turn,offset),emitter.position1e0);
        }
        seal_bolt(emitter,span);
        return;
    }

    auto& first=pool.active.front()->position10;
    first=(emitter.xSize!=0||emitter.ySize!=0)?
        spawn_position(emitter,owner_scale,services,true):emitter.position1e0;
    pool.active.back()->position10=target.position;
    const auto difference=subtract(first,target.position);
    if(difference==V3{})return;
    target.bolt_elapsed=0;
    const auto a=resident::normalize(difference);
    const V3 b{-a[1],a[2],-a[0]};
    const auto range=static_cast<double>(target.bolt_radius)>=0.01?cvtt(target.bolt_radius*100.0f):0;
    BoltSubdivision<Draws>{pool.active.data(),services,b,cross(a,b),range,owner_scale}.split(count/2,count/2);

    const auto length=std::sqrt(dot(difference,difference));
    const float spacing=(length/static_cast<float>(count))*0.5f;
    if(!(static_cast<double>(spacing)>=0.01))return;
    const auto steps=cvtt(spacing*100.0f);
    for(size_t i=1;i+1<count;++i){
        const bool positive=(services.random()&1)!=0;
        const auto draw=remainder(services.random(),steps);
        const float amount=static_cast<float>(static_cast<double>(draw)*0.01);
        auto& point=pool.active[i]->position10;
        for(size_t j=0;j<3;++j){
            const float component=positive?a[j]:-a[j];
            point[j]+=((component*amount)*target.zigzag)*target.part_scale;
        }
    }
}

// No birth, retirement or service callbacks on a stable CX chain. The same
// generator normally reached via Bridge::random remains the sole owner.
struct BoltDraws {
    cx_particle::Random& generator;
    int64_t random(){return generator.next();}
};
bool stable_bolt(const Emitter& emitter,const Pool& pool){
    return emitter.target.identity&&!emitter.chunk&&(pool.active.size()&1)
        &&cvtt(emitter.birthRate)==static_cast<int32_t>(pool.active.size());
}
void advance_bolt(Emitter& emitter,Pool& pool,float delta,cx_particle::Random& generator){
    emitter.target.bolt_elapsed+=delta;
    age_bolt(emitter,pool,delta);
    BoltDraws draws{generator};
    move_bolt(emitter,pool,draws);
}

void lightning(Emitter& emitter,Pool& pool,float delta,Services& services){
    auto& target=emitter.target;
    target.bolt_elapsed+=delta;
    const auto want=target.identity?std::max(0,cvtt(emitter.birthRate)):0;
    const auto count=static_cast<size_t>(want);
    const bool count_changed=count!=pool.active.size();
    while(pool.active.size()>count){
        auto* particle=pool.active.back();
        pool.retire(pool.active.size()-1);
        if(emitter.chunk)services.detached(particle);
    }
    if(!count){target.bolt_ready=false;return;}
    const float owner_scale=emitter.source.present?emitter.source.adjustedScale:1.0f;
    while(pool.active.size()<count){
        // Only a new slot runs the constructor. Reuse preserves the trail,
        // atlas, position and age. Each spare has one owner even on refill.
        Particle* particle;
        if(pool.free.empty())particle=create(emitter,pool,delta,services);
        else{particle=pool.free.back();pool.free.pop_back();}
        if(emitter.chunk)services.initialized(particle,owner_scale);
        randomize(*particle,emitter,services);
        pool.append(particle);
    }
    age_bolt(emitter,pool,delta);
    if(!(count&1)){even_bolt(emitter,pool,count_changed,services);return;}

    move_bolt(emitter,pool,services);
}
} // namespace cx_motion
